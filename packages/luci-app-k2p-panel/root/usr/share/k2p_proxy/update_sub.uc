#!/usr/bin/ucode
// Single source of truth for fetching Clash subscription URLs (256 KiB cap, SSRF guard,
// atomic lock), invoking import_clash.uc, recording UCI status without leaking URLs,
// and optionally reloading k2p_proxy only on success.
//
// Usage:
//   update_sub.uc [--url-file <path>] [--no-reload] [--no-status]
'use strict';

import * as fs from 'fs';
import { cursor } from 'uci';

const MAX_IMPORT_BYTES = 262144;
const MAX_URL_BYTES = 2048;
const LOCK_DIR = '/var/lock/k2p_sub_update.lock.d';
const LOCK_STALE_SEC = 120;
const IMPORTER = '/usr/share/k2p_proxy/import_clash.uc';

function out_json(obj) {
	printf('%.J\n', obj);
}

function now_stamp() {
	let lt = localtime();
	if (type(lt) != 'object')
		return '' + time();
	return sprintf('%04d-%02d-%02d %02d:%02d:%02d',
		lt.year, lt.mon, lt.mday, lt.hour, lt.min, lt.sec);
}

function is_blocked_ipv4(host) {
	let m = match(host, /^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$/);
	if (!m)
		return false;
	let a = int(m[1]);
	let b = int(m[2]);
	if (a == 0 || a == 10 || a == 127 || a >= 224)
		return true;
	if (a == 100 && b >= 64 && b <= 127)
		return true;
	if (a == 169 && b == 254)
		return true;
	if (a == 172 && b >= 16 && b <= 31)
		return true;
	if (a == 192 && b == 168)
		return true;
	return false;
}

function is_valid_public_http_url(url) {
	if (type(url) != 'string' || !length(url) || length(url) > MAX_URL_BYTES)
		return false;
	for (let i = 0; i < length(url); i++) {
		let c = ord(url, i);
		if (c == null || c <= 32 || c == 127)
			return false;
	}
	let m = match(url, /^https?:\/\/([^/?#:]+|\[\s*[^\]]+\s*\])(?::([0-9]{1,5}))?(?:[/?#].*)?$/i);
	if (!m)
		return false;
	let host = lc(trim(m[1]));
	if (host == '' || host == 'localhost' || substr(host, -10) == '.localhost' || substr(host, -6) == '.local')
		return false;
	// Reject IPv6 loopback / link-local / ULA literals
	if (substr(host, 0, 1) == '[') {
		let v6 = substr(host, 1, length(host) - 2);
		if (v6 == '::1' || v6 == '::' || match(v6, /^(fe[89ab]|fc|fd)/))
			return false;
	}
	if (is_blocked_ipv4(host))
		return false;
	if (m[2] != null && m[2] != '') {
		let p = int(m[2]);
		if (p < 1 || p > 65535)
			return false;
	}
	return true;
}

function ensure_lock_parent() {
	let st = fs.stat('/var/lock');
	if (!st || st.type != 'directory')
		fs.mkdir('/var/lock', 493);
}

// Atomic mkdir lock (avoids open+unlink race across concurrent cron/manual callers)
function acquire_lock() {
	ensure_lock_parent();
	if (fs.mkdir(LOCK_DIR, 448))
		return true;
	let st = fs.stat(LOCK_DIR);
	if (st && (time() - st.mtime) > LOCK_STALE_SEC) {
		fs.rmdir(LOCK_DIR);
		return fs.mkdir(LOCK_DIR, 448);
	}
	return false;
}

function release_lock() {
	fs.rmdir(LOCK_DIR);
}

function record_status(status_text) {
	let ctx = cursor();
	if (!ctx.get('k2p_proxy', 'global'))
		return;
	ctx.set('k2p_proxy', 'global', 'sub_last_update', now_stamp());
	ctx.set('k2p_proxy', 'global', 'sub_last_status', status_text);
	ctx.commit('k2p_proxy');
}

function finish(code, imported, skipped, active_node_cleared, message, reloaded, save_status) {
	if (save_status)
		record_status(message);
	release_lock();
	out_json({
		code: code,
		imported: imported,
		skipped: skipped,
		active_node_cleared: active_node_cleared,
		reloaded: reloaded,
		message: message
	});
	exit(code === 0 ? 0 : 1);
}

let url_file = '';
let no_reload = false;
let no_status = false;
for (let i = 0; i < length(ARGV); i++) {
	if (ARGV[i] == '--url-file' && i + 1 < length(ARGV)) {
		url_file = ARGV[i + 1];
		i++;
	}
	else if (ARGV[i] == '--no-reload') {
		no_reload = true;
	}
	else if (ARGV[i] == '--no-status') {
		no_status = true;
	}
}

if (!acquire_lock()) {
	out_json({
		code: 1,
		imported: 0,
		skipped: 0,
		active_node_cleared: false,
		reloaded: false,
		message: 'Subscription update already in progress'
	});
	exit(1);
}

let ctx = cursor();
let url = '';
if (url_file != '') {
	let raw = fs.readfile(url_file);
	url = trim(raw ?? '');
}
else {
	url = trim('' + (ctx.get('k2p_proxy', 'global', 'sub_url') ?? ''));
}

let save_status = !no_status;

if (url == '')
	finish(1, 0, 0, false, 'Subscription URL is empty', false, false);

if (!is_valid_public_http_url(url))
	finish(1, 0, 0, false, 'Only public http:// and https:// URLs are allowed', false, save_status);

let ts = clock(true);
let base = ts ? sprintf('%d_%d', ts[0], ts[1]) : sprintf('%d', time());
let tmp_path = sprintf('/tmp/k2p_sub_%s.yaml', base);
let tmp_fd = fs.open(tmp_path, 'wx', 0600);
if (!tmp_fd)
	finish(1, 0, 0, false, 'Failed to create temp file', false, save_status);

let q_url = sprintf("'%s'", replace(url, /'/g, "'\\''"));
let dl = fs.popen(sprintf("/bin/uclient-fetch -q -T 15 -U 'clash-verge/v2.0.0' -O - %s 2>/dev/null", q_url), 'r');
if (!dl) {
	tmp_fd.close();
	fs.unlink(tmp_path);
	finish(1, 0, 0, false, 'Failed to download subscription URL', false, save_status);
}

let total = 0;
let too_big = false;
let write_ok = true;
while (true) {
	let chunk = dl.read(8192);
	if (chunk == null || !length(chunk))
		break;
	total += length(chunk);
	if (total > MAX_IMPORT_BYTES) {
		too_big = true;
		break;
	}
	if (tmp_fd.write(chunk) == null) {
		write_ok = false;
		break;
	}
}

let dl_rc = dl.close();
let flushed = (!too_big && write_ok) ? tmp_fd.flush() : false;
let closed = tmp_fd.close();

if (too_big) {
	fs.unlink(tmp_path);
	finish(1, 0, 0, false, 'YAML content exceeds 256 KiB limit', false, save_status);
}
if (dl_rc !== 0) {
	fs.unlink(tmp_path);
	finish(1, 0, 0, false, 'Failed to download subscription URL', false, save_status);
}
if (!write_ok || !flushed || !closed) {
	fs.unlink(tmp_path);
	finish(1, 0, 0, false, 'Failed to write temp file', false, save_status);
}
if (total <= 0) {
	fs.unlink(tmp_path);
	finish(1, 0, 0, false, 'Downloaded subscription is empty', false, save_status);
}

let imp = fs.popen(sprintf('/usr/bin/ucode %s %s 2>/dev/null', IMPORTER, tmp_path), 'r');
if (!imp) {
	fs.unlink(tmp_path);
	finish(1, 0, 0, false, 'Failed to launch Clash importer', false, save_status);
}
let imp_raw = trim(imp.read('all') ?? '');
let imp_rc = imp.close();
fs.unlink(tmp_path);

if (imp_rc !== 0 && !length(imp_raw))
	finish(1, 0, 0, false, 'Clash import failed', false, save_status);

let parsed = null;
try {
	parsed = json(imp_raw);
}
catch (e) {
	finish(1, 0, 0, false, 'Invalid importer response', false, save_status);
}
if (type(parsed) != 'object')
	finish(1, 0, 0, false, 'Invalid importer response', false, save_status);

let code = (type(parsed.code) == 'int') ? parsed.code : 1;
let imported = int(parsed.imported) || 0;
let skipped = int(parsed.skipped) || 0;
let cleared = (parsed.active_node_cleared == true);
let msg = type(parsed.message) == 'string' ? parsed.message : (code === 0 ? '' : 'Import failed');

if (code !== 0)
	finish(1, imported, skipped, cleared, msg, false, save_status);

if (save_status)
	record_status(msg);

let reloaded = false;
if (!no_reload) {
	let rctx = cursor();
	let enabled = trim('' + (rctx.get('k2p_proxy', 'global', 'enabled') ?? '0'));
	let active = trim('' + (rctx.get('k2p_proxy', 'global', 'node') ?? ''));
	let auto_fo = trim('' + (rctx.get('k2p_proxy', 'global', 'auto_failover') ?? '1'));
	if (enabled == '1' && (active != '' || auto_fo == '1')) {
		if (system(['/bin/sh', '-c', '/etc/init.d/k2p_proxy reload >/dev/null 2>&1'], 15000) === 0)
			reloaded = true;
	}
}

release_lock();
out_json({
	code: 0,
	imported: imported,
	skipped: skipped,
	active_node_cleared: cleared,
	reloaded: reloaded,
	message: msg
});
exit(0);
