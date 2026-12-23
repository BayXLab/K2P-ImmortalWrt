#!/usr/bin/ucode
/*
 * SPDX-License-Identifier: Apache-2.0
 * Native OpenWrt 24.10 RPCD ucode backend for luci.k2p_panel.
 * Runs in-process inside rpcd (0 subprocess spawns per status poll).
 *
 * Debug commands on router SSH:
 *   ubus call luci.k2p_panel status
 *   ubus call luci.k2p_panel run_action '{"action":"reload_proxy"}'
 */

'use strict';

import { lsdir, open, popen, readfile, unlink } from 'fs';
import { cursor } from 'uci';
import { statvfs } from 'luci.core';

const MAX_IMPORT_BYTES = 262144;
const MAX_URL_BYTES = 2048;

function parse_bool(val) {
	if (val == null)
		return 0;
	const s = lc(trim('' + val));
	return (s == '1' || s == 'yes' || s == 'true' || s == 'on' || s == 'enabled') ? 1 : 0;
}

function parse_interval(val) {
	const s = trim('' + (val ?? ''));
	if (!match(s, /^[0-9]+$/))
		return 5;
	const n = int(s);
	if (n < 2)
		return 2;
	if (n > 60)
		return 60;
	return n;
}

function read_meminfo() {
	let total = 0;
	let avail = 0;
	const content = readfile('/proc/meminfo') ?? '';

	for (let line in split(content, '\n')) {
		let m = match(line, /^MemTotal:\s+([0-9]+)/);
		if (m)
			total = int(m[1]);
		else {
			m = match(line, /^MemAvailable:\s+([0-9]+)/);
			if (m)
				avail = int(m[1]);
		}
		if (total > 0 && avail > 0)
			break;
	}

	return { total, avail };
}

function scan_processes() {
	let singbox = false;
	let chinadns = false;

	for (let entry in (lsdir('/proc') ?? [])) {
		if (!match(entry, /^[0-9]+$/))
			continue;

		const comm = trim(readfile(`/proc/${entry}/comm`) ?? '');
		if (comm == 'sing-box')
			singbox = true;
		else if (comm == 'chinadns-ng')
			chinadns = true;

		if (singbox && chinadns)
			break;
	}

	return { singbox, chinadns };
}

function read_overlay() {
	const ov = statvfs('/overlay');
	if (!ov || ov.blocks <= 0)
		return { total_kb: 0, used_kb: 0, avail_kb: 0 };

	const unit = ov.frsize || ov.bsize || 0;
	if (unit <= 0)
		return { total_kb: 0, used_kb: 0, avail_kb: 0 };

	const used_blocks = ov.blocks > ov.bfree ? ov.blocks - ov.bfree : 0;
	return {
		total_kb: int((unit * ov.blocks) / 1024),
		used_kb: int((unit * used_blocks) / 1024),
		avail_kb: int((unit * ov.bavail) / 1024)
	};
}

function is_valid_http_url(url) {
	if (!length(url) || length(url) > MAX_URL_BYTES)
		return false;
	if (!match(url, /^https?:\/\/.+/))
		return false;
	for (let i = 0; i < length(url); i++) {
		const c = ord(url, i);
		if (c == null || c <= 32 || c == 127)
			return false;
	}
	return true;
}

function create_temp_yaml() {
	const ts = clock(true);
	const base = ts ? `${ts[0]}_${ts[1]}` : `${time()}`;
	const tmp_path = `/tmp/k2p_clash_${base}.yaml`;
	const fd = open(tmp_path, 'wx', 0600);
	if (!fd)
		return null;
	return { path: tmp_path, fd };
}

function run_import_file(tmp_path) {
	const fd = popen(`/usr/bin/ucode /usr/share/k2p_proxy/import_clash.uc ${tmp_path} 2>/dev/null`, 'r');
	if (!fd)
		return { code: 1, imported: 0, skipped: 0, message: 'Failed to launch Clash importer' };

	const raw = trim(fd.read('all') ?? '');
	const rc = fd.close();
	if (rc !== 0 && !length(raw))
		return { code: 1, imported: 0, skipped: 0, message: 'Clash import failed' };

	let parsed = null;
	try {
		parsed = json(raw);
	}
	catch (e) {
		return { code: 1, imported: 0, skipped: 0, message: 'Invalid importer response' };
	}

	if (type(parsed) != 'object')
		return { code: 1, imported: 0, skipped: 0, message: 'Invalid importer response' };

	const code = (type(parsed.code) == 'int') ? parsed.code : 1;
	return {
		code: code,
		imported: int(parsed.imported) || 0,
		skipped: int(parsed.skipped) || 0,
		active_node_cleared: parsed.active_node_cleared == true,
		message: type(parsed.message) == 'string' ? parsed.message : (code === 0 ? '' : 'Import failed')
	};
}

function redact_log_line(line) {
	let s = replace(line, /(token|password|passwd|key|secret|uuid)=[^&\s"']*/gi, '$1=***');
	s = replace(s, /(https?:\/\/[^\s/?#"']+)[^\s"']*/gi, '$1/***');
	return s;
}

const VALID_MODES = {
	chnroute: true,
	gfw: true,
	domain_list: true,
	global: true
};

const methods = {
	status: {
		call: function() {
			const uci = cursor();
			const cfg = uci.get_all('k2p_panel', 'global') ?? {};
			const p_cfg = uci.get_all('k2p_proxy', 'global') ?? {};
			const mem = read_meminfo();
			const ov = read_overlay();
			const proc = scan_processes();

			const active_node = type(p_cfg.node) == 'string' ? p_cfg.node : '';
			const auto_failover = parse_bool(p_cfg.auto_failover ?? '1');
			const sub_auto_update = parse_bool(p_cfg.sub_auto_update ?? '0');
			const sub_last_update = type(p_cfg.sub_last_update) == 'string' ? p_cfg.sub_last_update : '';
			const sub_last_status = type(p_cfg.sub_last_status) == 'string' ? p_cfg.sub_last_status : '';
			let node_count = 0;
			uci.foreach('k2p_proxy', 'node', function() {
				node_count++;
			});
			const max_s = trim('' + (p_cfg.failover_max_nodes ?? '6'));
			const max_nodes = match(max_s, /^[0-9]+$/) ? int(max_s) : 6;
			const failover_pool_count = (max_nodes > 0 && max_nodes < node_count) ? max_nodes : node_count;
			let active_node_remark = '';
			if (length(active_node)) {
				const n_cfg = uci.get_all('k2p_proxy', active_node);
				if (type(n_cfg) == 'object')
					active_node_remark = n_cfg.remarks || n_cfg.server || active_node;
			}

			const load_parts = split(trim(readfile('/proc/loadavg') ?? ''), /\s+/);
			const load_avg = length(load_parts) >= 3
				? `${load_parts[0]} ${load_parts[1]} ${load_parts[2]}`
				: '0 0 0';

			const up_parts = split(trim(readfile('/proc/uptime') ?? ''), /\s+/);
			const uptime_sec = int(split(up_parts[0] ?? '0', '.')[0]) || 0;

			return {
				enabled: parse_bool(cfg.enabled),
				custom_note: cfg.custom_note ?? '',
				refresh_interval: parse_interval(cfg.refresh_interval),
				uptime: uptime_sec,
				load_avg: load_avg,
				mem_total_kb: mem.total,
				mem_avail_kb: mem.avail,
				overlay_total_kb: ov.total_kb,
				overlay_used_kb: ov.used_kb,
				overlay_avail_kb: ov.avail_kb,
				singbox_running: proc.singbox,
				chinadns_running: proc.chinadns,
				proxy_running: (proc.singbox || proc.chinadns) ? 1 : 0,
				proxy_enabled: parse_bool(p_cfg.enabled),
				proxy_mode: type(p_cfg.proxy_mode) == 'string' ? p_cfg.proxy_mode : 'gfw',
				active_node: active_node,
				active_node_remark: active_node_remark,
				auto_failover: auto_failover,
				node_count: node_count,
				failover_pool_count: failover_pool_count,
				sub_auto_update: sub_auto_update,
				sub_last_update: sub_last_update,
				sub_last_status: sub_last_status
			};
		}
	},

	run_action: {
		args: { action: 'string' },
		call: function(req) {
			const action = req.args?.action;
			if (type(action) != 'string' || !length(action))
				return { code: 1, message: 'Invalid action' };

			switch (action) {
			case 'reload_panel':
				if (system(['/bin/sh', '-c', '/etc/init.d/k2p_panel reload >/dev/null 2>&1'], 10000) !== 0)
					return { code: 1, message: 'Failed to reload panel service' };
				return { code: 0, message: 'Panel service reloaded' };

			case 'reload_proxy':
				if (system(['/bin/sh', '-c', '/etc/init.d/k2p_proxy reload >/dev/null 2>&1'], 15000) !== 0)
					return { code: 1, message: 'Failed to reload proxy service' };
				return { code: 0, message: 'Proxy service reloaded' };

			case 'drop_caches': {
				if (system(['/bin/sync'], 10000) !== 0)
					return { code: 1, message: 'Failed to sync filesystems' };

				const fd = open('/proc/sys/vm/drop_caches', 'w');
				if (!fd)
					return { code: 1, message: 'Failed to open drop_caches' };

				const written = fd.write('1\n');
				const flushed = fd.flush();
				const closed = fd.close();
				if (written == null || !flushed || !closed)
					return { code: 1, message: 'Failed to drop page caches' };

				return { code: 0, message: 'Page caches dropped' };
			}

			default:
				return { code: 1, message: 'Unknown action' };
			}
		}
	},

	import_clash: {
		args: { content: 'string' },
		call: function(req) {
			const content = req.args?.content;
			if (type(content) != 'string' || !length(trim(content)))
				return { code: 1, imported: 0, skipped: 0, message: 'YAML content is empty' };
			if (length(content) > MAX_IMPORT_BYTES)
				return { code: 1, imported: 0, skipped: 0, message: 'YAML content exceeds 256 KiB limit' };

			const tmp = create_temp_yaml();
			if (!tmp)
				return { code: 1, imported: 0, skipped: 0, message: 'Failed to create temp file' };

			const written = tmp.fd.write(content);
			const flushed = tmp.fd.flush();
			const closed = tmp.fd.close();
			if (written == null || !flushed || !closed) {
				unlink(tmp.path);
				return { code: 1, imported: 0, skipped: 0, message: 'Failed to write temp file' };
			}

			const res = run_import_file(tmp.path);
			unlink(tmp.path);
			return res;
		}
	},

	import_url: {
		args: { url: 'string' },
		call: function(req) {
			const raw_url = req.args?.url;
			if (type(raw_url) != 'string')
				return { code: 1, imported: 0, skipped: 0, message: 'Invalid subscription URL' };

			const url = trim(raw_url);
			if (!is_valid_http_url(url))
				return { code: 1, imported: 0, skipped: 0, message: 'Only http:// and https:// URLs are allowed' };

			const tmp = create_temp_yaml();
			if (!tmp)
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, message: 'Failed to create temp file' };

			const q_url = `'${replace(url, /'/g, "'\\''")}'`;
			const dl = popen(`/bin/uclient-fetch -q -T 15 -U 'clash-verge/v2.0.0' -O - ${q_url} 2>/dev/null`, 'r');
			if (!dl) {
				tmp.fd.close();
				unlink(tmp.path);
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, message: 'Failed to download subscription URL' };
			}

			let total = 0;
			let too_big = false;
			let write_ok = true;
			while (true) {
				const chunk = dl.read(8192);
				if (chunk == null || !length(chunk))
					break;
				total += length(chunk);
				if (total > MAX_IMPORT_BYTES) {
					too_big = true;
					break;
				}
				if (tmp.fd.write(chunk) == null) {
					write_ok = false;
					break;
				}
			}

			const dl_rc = dl.close();
			const flushed = (!too_big && write_ok) ? tmp.fd.flush() : false;
			const closed = tmp.fd.close();

			if (too_big) {
				unlink(tmp.path);
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, message: 'YAML content exceeds 256 KiB limit' };
			}
			if (dl_rc !== 0) {
				unlink(tmp.path);
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, message: 'Failed to download subscription URL' };
			}
			if (!write_ok || !flushed || !closed) {
				unlink(tmp.path);
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, message: 'Failed to write temp file' };
			}
			if (total <= 0) {
				unlink(tmp.path);
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, message: 'Downloaded subscription is empty' };
			}

			const res = run_import_file(tmp.path);
			unlink(tmp.path);
			return res;
		}
	},

	update_sub: {
		args: { url: 'string' },
		call: function(req) {
			let url_tmp = '';
			if (type(req.args?.url) == 'string' && length(trim(req.args.url)) > 0) {
				const url = trim(req.args.url);
				if (!is_valid_http_url(url))
					return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, reloaded: false, message: 'Only http:// and https:// URLs are allowed' };
				const ts = clock(true);
				const base = ts ? `${ts[0]}_${ts[1]}` : `${time()}`;
				url_tmp = `/tmp/k2p_url_${base}.txt`;
				const ufd = open(url_tmp, 'wx', 0600);
				if (!ufd)
					return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, reloaded: false, message: 'Failed to create temp file' };
				const ok_w = ufd.write(url) != null;
				const ok_f = ufd.flush();
				const ok_c = ufd.close();
				if (!ok_w || !ok_f || !ok_c) {
					unlink(url_tmp);
					return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, reloaded: false, message: 'Failed to write temp file' };
				}
			}

			const cmd = length(url_tmp)
				? `/usr/bin/ucode /usr/share/k2p_proxy/update_sub.uc --url-file ${url_tmp} 2>/dev/null`
				: `/usr/bin/ucode /usr/share/k2p_proxy/update_sub.uc 2>/dev/null`;
			const fd = popen(cmd, 'r');
			if (!fd) {
				if (length(url_tmp))
					unlink(url_tmp);
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, reloaded: false, message: 'Failed to launch subscription updater' };
			}

			const raw = trim(fd.read('all') ?? '');
			fd.close();
			if (length(url_tmp))
				unlink(url_tmp);

			let parsed = null;
			try {
				parsed = json(raw);
			}
			catch (e) {
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, reloaded: false, message: 'Invalid updater response' };
			}
			if (type(parsed) != 'object')
				return { code: 1, imported: 0, skipped: 0, active_node_cleared: false, reloaded: false, message: 'Invalid updater response' };

			const code = (type(parsed.code) == 'int') ? parsed.code : 1;
			return {
				code: code,
				imported: int(parsed.imported) || 0,
				skipped: int(parsed.skipped) || 0,
				active_node_cleared: parsed.active_node_cleared == true,
				reloaded: parsed.reloaded == true,
				message: type(parsed.message) == 'string' ? parsed.message : (code === 0 ? '' : 'Import failed')
			};
		}
	},

	list_nodes: {
		call: function() {
			const uci = cursor();
			const p_cfg = uci.get_all('k2p_proxy', 'global') ?? {};
			const active_node = type(p_cfg.node) == 'string' ? p_cfg.node : '';
			const nodes = [];

			// Intentionally omit password/uuid/server/port/sni/sub_url so secrets never leave the router
			uci.foreach('k2p_proxy', 'node', function(s) {
				const id = s['.name'];
				push(nodes, {
					id: id,
					remarks: type(s.remarks) == 'string' && length(s.remarks) ? s.remarks : id,
					protocol: type(s.protocol) == 'string' ? lc(s.protocol) : 'unknown',
					tls: parse_bool(s.tls),
					imported: parse_bool(s.imported),
					is_active: (id == active_node) ? 1 : 0
				});
			});

			return {
				code: 0,
				proxy_enabled: parse_bool(p_cfg.enabled),
				proxy_mode: type(p_cfg.proxy_mode) == 'string' ? p_cfg.proxy_mode : 'chnroute',
				active_node: active_node,
				auto_failover: parse_bool(p_cfg.auto_failover ?? '1'),
				failover_interval: type(p_cfg.failover_interval) == 'string' ? p_cfg.failover_interval : '2m',
				failover_max_nodes: int(p_cfg.failover_max_nodes ?? '6') || 0,
				nodes: nodes
			};
		}
	},

	set_proxy: {
		args: {
			enabled: 'string',
			proxy_mode: 'string',
			node: 'string',
			auto_failover: 'string'
		},
		call: function(req) {
			const args = req.args ?? {};
			const uci = cursor();
			if (!uci.get('k2p_proxy', 'global'))
				return { code: 1, reloaded: false, message: 'Missing k2p_proxy global config' };

			let changed = false;

			if (args.enabled != null) {
				const ev = trim('' + args.enabled);
				if (ev != '0' && ev != '1')
					return { code: 1, reloaded: false, message: 'Invalid enabled value' };
				uci.set('k2p_proxy', 'global', 'enabled', ev);
				changed = true;
			}

			if (args.proxy_mode != null) {
				const mv = lc(trim('' + args.proxy_mode));
				if (!VALID_MODES[mv])
					return { code: 1, reloaded: false, message: 'Invalid proxy_mode value' };
				uci.set('k2p_proxy', 'global', 'proxy_mode', mv);
				changed = true;
			}

			if (args.auto_failover != null) {
				const fv = trim('' + args.auto_failover);
				if (fv != '0' && fv != '1')
					return { code: 1, reloaded: false, message: 'Invalid auto_failover value' };
				uci.set('k2p_proxy', 'global', 'auto_failover', fv);
				changed = true;
			}

			if (args.node != null) {
				const nv = trim('' + args.node);
				if (length(nv)) {
					if (!match(nv, /^[A-Za-z0-9_]+$/))
						return { code: 1, reloaded: false, message: 'Invalid node id' };
					const target = uci.get_all('k2p_proxy', nv);
					if (!target || target['.type'] != 'node')
						return { code: 1, reloaded: false, message: 'Node not found' };
				}
				uci.set('k2p_proxy', 'global', 'node', nv);
				changed = true;
			}

			if (!changed)
				return { code: 1, reloaded: false, message: 'No parameters provided' };

			if (!uci.commit('k2p_proxy'))
				return { code: 1, reloaded: false, message: 'Failed to commit k2p_proxy config' };

			if (system(['/bin/sh', '-c', '/etc/init.d/k2p_proxy reload >/dev/null 2>&1'], 15000) !== 0)
				return { code: 1, reloaded: false, message: 'Failed to reload proxy service' };

			return { code: 0, reloaded: true, message: 'Proxy service reloaded' };
		}
	},

	get_logs: {
		args: { limit: 0 },
		call: function(req) {
			let limit = int(req.args?.limit ?? 30);
			if (limit < 10)
				limit = 10;
			if (limit > 80)
				limit = 80;

			const fd = popen('/sbin/logread 2>/dev/null', 'r');
			if (!fd)
				return { code: 1, lines: [], message: 'Failed to read system log' };

			const raw = fd.read('all') ?? '';
			fd.close();

			const matched = [];
			if (length(raw)) {
				for (let line in split(raw, '\n')) {
					if (match(line, /k2p_proxy|sing-box|k2p_panel/)) {
						const cleaned = trim(redact_log_line(line));
						if (length(cleaned))
							push(matched, cleaned);
					}
				}
			}

			const start = length(matched) > limit ? length(matched) - limit : 0;
			const lines = [];
			for (let i = start; i < length(matched); i++)
				push(lines, matched[i]);

			return { code: 0, lines: lines };
		}
	}
};

return { 'luci.k2p_panel': methods };
