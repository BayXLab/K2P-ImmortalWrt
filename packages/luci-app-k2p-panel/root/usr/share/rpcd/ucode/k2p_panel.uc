#!/usr/bin/ucode
/*
 * SPDX-License-Identifier: Apache-2.0
 * Native OpenWrt 24.10 RPCD ucode backend for luci.k2p_panel.
 * Runs in-process inside rpcd (0 subprocess spawns per status poll).
 *
 * Debug commands on router SSH:
 *   ubus call luci.k2p_panel status
 *   ubus call luci.k2p_panel run_action '{"action":"reload_panel"}'
 */

'use strict';

import { lsdir, open, readfile } from 'fs';
import { cursor } from 'uci';
import { statvfs } from 'luci.core';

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

const methods = {
	status: {
		call: function() {
			const uci = cursor();
			const cfg = uci.get_all('k2p_panel', 'global') ?? {};
			const mem = read_meminfo();
			const ov = read_overlay();
			const proc = scan_processes();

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
				proxy_running: (proc.singbox || proc.chinadns) ? 1 : 0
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
	}
};

return { 'luci.k2p_panel': methods };
