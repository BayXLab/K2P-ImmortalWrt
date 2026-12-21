#!/usr/bin/ucode
// Parses Clash YAML proxy subscriptions (inline flow maps and multi-line block mappings)
// and updates imported='1' node sections in /etc/config/k2p_proxy.
'use strict';

import * as fs from 'fs';
import { cursor } from 'uci';

const MAX_BYTES = 262144; // 256 KiB safety cap (matches k2p_panel.uc)

const SKIP_NAME_PATTERNS = [
	'剩余流量', '距离下次', '套餐到期', '过期', '到期时间', '重置', '官网', '更新'
];

const PROTO_ALIAS = {
	anytls: 'anytls',
	hysteria2: 'hysteria2',
	hy2: 'hysteria2',
	vless: 'vless',
	trojan: 'trojan',
	vmess: 'vmess',
	ss: 'shadowsocks',
	shadowsocks: 'shadowsocks'
};

const SUPPORTED_TRANSPORTS = {
	'': true,
	tcp: true,
	ws: true,
	http: true,
	httpupgrade: true
};

function out_json(obj) {
	printf('%J\n', obj);
}

function fail(msg) {
	out_json({ code: 1, imported: 0, skipped: 0, active_node_cleared: false, message: msg });
	exit(1);
}

function unquote(s) {
	s = trim('' + (s ?? ''));
	if (length(s) >= 2) {
		let f = substr(s, 0, 1);
		let l = substr(s, length(s) - 1, 1);
		if (f == '"' && l == '"') {
			let inner = substr(s, 1, length(s) - 2);
			inner = replace(inner, /\\"/g, '"');
			inner = replace(inner, /\\\\/g, '\\');
			return inner;
		}
		if (f == "'" && l == "'") {
			let inner = substr(s, 1, length(s) - 2);
			return replace(inner, /''/g, "'");
		}
	}
	if (lc(s) == 'null' || s == '~')
		return '';
	return s;
}

function strip_inline_comment(s) {
	let in_sq = false;
	let in_dq = false;
	let esc = false;
	let len = length(s);
	for (let i = 0; i < len; i++) {
		let c = substr(s, i, 1);
		if (esc) {
			esc = false;
			continue;
		}
		if (c == '\\' && in_dq) {
			esc = true;
			continue;
		}
		if (c == "'" && !in_dq)
			in_sq = !in_sq;
		else if (c == '"' && !in_sq)
			in_dq = !in_dq;
		else if (c == '#' && !in_sq && !in_dq && (i == 0 || substr(s, i - 1, 1) == ' ' || substr(s, i - 1, 1) == '\t'))
			return trim(substr(s, 0, i));
	}
	return trim(s);
}

function split_top_level(s, delim) {
	let parts = [];
	let cur = '';
	let depth_brace = 0;
	let depth_bracket = 0;
	let in_sq = false;
	let in_dq = false;
	let esc = false;
	let len = length(s);

	for (let i = 0; i < len; i++) {
		let c = substr(s, i, 1);
		if (esc) {
			cur += c;
			esc = false;
			continue;
		}
		if (c == '\\' && in_dq) {
			cur += c;
			esc = true;
			continue;
		}
		if (c == "'" && !in_dq)
			in_sq = !in_sq;
		else if (c == '"' && !in_sq)
			in_dq = !in_dq;
		else if (!in_sq && !in_dq) {
			if (c == '{')
				depth_brace++;
			else if (c == '}' && depth_brace > 0)
				depth_brace--;
			else if (c == '[')
				depth_bracket++;
			else if (c == ']' && depth_bracket > 0)
				depth_bracket--;
			else if (c == delim && depth_brace == 0 && depth_bracket == 0) {
				push(parts, trim(cur));
				cur = '';
				continue;
			}
		}
		cur += c;
	}
	if (trim(cur) != '')
		push(parts, trim(cur));
	return parts;
}

function find_kv_colon(s) {
	let in_sq = false;
	let in_dq = false;
	let esc = false;
	let len = length(s);
	for (let i = 0; i < len; i++) {
		let c = substr(s, i, 1);
		if (esc) {
			esc = false;
			continue;
		}
		if (c == '\\' && in_dq) {
			esc = true;
			continue;
		}
		if (c == "'" && !in_dq)
			in_sq = !in_sq;
		else if (c == '"' && !in_sq)
			in_dq = !in_dq;
		else if (c == ':' && !in_sq && !in_dq) {
			let nxt = (i + 1 < len) ? substr(s, i + 1, 1) : '';
			if (nxt == '' || nxt == ' ' || nxt == '\t')
				return i;
		}
	}
	return -1;
}

function parse_flow_list(s) {
	s = trim(s);
	if (substr(s, 0, 1) != '[' || substr(s, length(s) - 1, 1) != ']')
		return [];
	let out = [];
	for (let item in split_top_level(substr(s, 1, length(s) - 2), ',')) {
		let v = unquote(item);
		if (v != '')
			push(out, v);
	}
	return out;
}

function parse_flow_map(s) {
	s = trim(s);
	if (substr(s, 0, 1) != '{' || substr(s, length(s) - 1, 1) != '}')
		return null;
	let obj = {};
	for (let entry in split_top_level(substr(s, 1, length(s) - 2), ',')) {
		let idx = find_kv_colon(entry);
		if (idx <= 0)
			continue;
		let k = unquote(substr(entry, 0, idx));
		let raw_v = trim(substr(entry, idx + 1));
		if (substr(raw_v, 0, 1) == '{' && substr(raw_v, length(raw_v) - 1, 1) == '}')
			obj[k] = parse_flow_map(raw_v);
		else if (substr(raw_v, 0, 1) == '[' && substr(raw_v, length(raw_v) - 1, 1) == ']')
			obj[k] = parse_flow_list(raw_v);
		else
			obj[k] = unquote(raw_v);
	}
	return obj;
}

function count_indent(line) {
	let n = 0;
	let len = length(line);
	for (let i = 0; i < len; i++) {
		let c = substr(line, i, 1);
		if (c == ' ')
			n++;
		else if (c == '\t')
			n += 2;
		else
			break;
	}
	return n;
}

function parse_proxies(yaml_text) {
	let lines = split(replace(yaml_text, /\r\n/g, '\n'), '\n');
	let in_proxies = false;
	let proxies_indent = 0;
	let item_indent = -1;
	let proxies = [];
	let cur = null;
	let sub_key = null;
	let sub_indent = -1;
	let sub2_key = null;
	let sub2_indent = -1;

	function flush_cur() {
		if (cur != null) {
			push(proxies, cur);
			cur = null;
		}
		sub_key = null;
		sub_indent = -1;
		sub2_key = null;
		sub2_indent = -1;
	}

	function assign_value(target, k, raw_v) {
		if (raw_v == '') {
			return 'empty';
		}
		if (substr(raw_v, 0, 1) == '{' && substr(raw_v, length(raw_v) - 1, 1) == '}') {
			target[k] = parse_flow_map(raw_v);
			return 'value';
		}
		if (substr(raw_v, 0, 1) == '[' && substr(raw_v, length(raw_v) - 1, 1) == ']') {
			target[k] = parse_flow_list(raw_v);
			return 'value';
		}
		target[k] = unquote(raw_v);
		return 'value';
	}

	for (let raw_line in lines) {
		let line = replace(raw_line, /\r$/, '');
		let stripped = trim(line);
		if (stripped == '' || substr(stripped, 0, 1) == '#')
			continue;

		let indent = count_indent(line);

		if (!in_proxies) {
			if (match(strip_inline_comment(stripped), /^proxies:\s*$/)) {
				in_proxies = true;
				proxies_indent = indent;
			}
			continue;
		}

		// Exit proxies section on a top-level sibling key
		if (indent <= proxies_indent && substr(stripped, 0, 1) != '-') {
			flush_cur();
			break;
		}

		// List item start
		if (substr(stripped, 0, 1) == '-' && (length(stripped) == 1 || substr(stripped, 1, 1) == ' ')) {
			// Check if this '-' belongs to a nested list under cur (e.g. alpn: \n  - h2)
			if (cur != null && sub_key != null && indent > item_indent) {
				let item_val = unquote(strip_inline_comment(trim(substr(stripped, 1))));
				if (sub2_key != null && indent > sub2_indent) {
					if (type(cur[sub_key]) != 'object')
						cur[sub_key] = {};
					if (type(cur[sub_key][sub2_key]) != 'array')
						cur[sub_key][sub2_key] = [];
					if (item_val != '')
						push(cur[sub_key][sub2_key], item_val);
				}
				else {
					if (type(cur[sub_key]) != 'array')
						cur[sub_key] = [];
					if (item_val != '')
						push(cur[sub_key], item_val);
				}
				continue;
			}

			flush_cur();
			item_indent = indent;
			let rest = strip_inline_comment(trim(substr(stripped, 1)));
			if (substr(rest, 0, 1) == '{' && substr(rest, length(rest) - 1, 1) == '}') {
				let flow = parse_flow_map(rest);
				if (flow)
					push(proxies, flow);
				continue;
			}
			cur = {};
			if (rest != '') {
				let idx = find_kv_colon(rest);
				if (idx > 0) {
					let k = unquote(substr(rest, 0, idx));
					let v = trim(substr(rest, idx + 1));
					if (assign_value(cur, k, v) == 'empty') {
						sub_key = k;
						sub_indent = indent + 2;
					}
				}
			}
			continue;
		}

		if (cur == null)
			continue;

		let content = strip_inline_comment(stripped);
		let idx = find_kv_colon(content);
		if (idx <= 0)
			continue;
		let k = unquote(substr(content, 0, idx));
		let v = trim(substr(content, idx + 1));

		if (sub_key != null && indent >= sub_indent) {
			if (sub2_key != null && indent >= sub2_indent) {
				if (type(cur[sub_key]) != 'object')
					cur[sub_key] = {};
				if (type(cur[sub_key][sub2_key]) != 'object')
					cur[sub_key][sub2_key] = {};
				assign_value(cur[sub_key][sub2_key], k, v);
			}
			else {
				sub2_key = null;
				sub2_indent = -1;
				if (type(cur[sub_key]) != 'object')
					cur[sub_key] = {};
				if (assign_value(cur[sub_key], k, v) == 'empty') {
					sub2_key = k;
					sub2_indent = indent + 2;
				}
			}
		}
		else {
			sub_key = null;
			sub_indent = -1;
			sub2_key = null;
			sub2_indent = -1;
			if (assign_value(cur, k, v) == 'empty') {
				sub_key = k;
				sub_indent = indent + 2;
			}
		}
	}

	flush_cur();
	return proxies;
}

function is_banner_name(name) {
	for (let p in SKIP_NAME_PATTERNS) {
		if (index(name, p) >= 0)
			return true;
	}
	return false;
}

function bool_str(v, fallback) {
	if (v == null || v == '')
		return fallback;
	let s = lc(trim('' + v));
	return (s == 'true' || s == '1' || s == 'yes') ? '1' : '0';
}

function is_valid_host(s) {
	if (type(s) != 'string' || length(s) == 0 || length(s) > 253)
		return false;
	let m = match(s, /^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$/);
	if (m) {
		for (let i = 1; i <= 4; i++) {
			let n = int(m[i]);
			if (n < 0 || n > 255)
				return false;
		}
		return true;
	}
	return index(s, '.') >= 0 && match(lc(s), /^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/) != null && index(s, '..') < 0;
}

function normalize_node(raw) {
	if (type(raw) != 'object')
		return null;

	let name = trim('' + (raw.name ?? ''));
	if (name == '' || is_banner_name(name))
		return null;

	let raw_type = lc(trim('' + (raw.type ?? '')));
	let proto = PROTO_ALIAS[raw_type];
	if (!proto)
		return null;

	// Skip Reality nodes because the minimal k2p_proxy schema does not carry reality public_key/short_id
	if (raw['reality-opts'] != null)
		return null;

	let server = trim('' + (raw.server ?? ''));
	if (!is_valid_host(server))
		return null;

	let port_s = trim('' + (raw.port ?? ''));
	if (!match(port_s, /^[0-9]+$/))
		return null;
	let port = int(port_s);
	if (port < 1 || port > 65535)
		return null;

	let net = lc(trim('' + (raw.network ?? '')));
	if (!SUPPORTED_TRANSPORTS[net])
		return null;
	let transport = (net == 'tcp') ? '' : net;

	let node = {
		remarks: name,
		protocol: proto,
		server: server,
		port: '' + port,
		imported: '1',
		tls: (proto == 'anytls' || proto == 'hysteria2' || proto == 'trojan') ? '1' : '0',
		insecure: bool_str(raw['skip-cert-verify'], '0')
	};

	if (raw.tls != null && proto != 'hysteria2' && proto != 'shadowsocks')
		node.tls = bool_str(raw.tls, node.tls);

	let sni = trim('' + (raw.sni ?? raw.servername ?? ''));
	if (sni != '')
		node.sni = sni;

	let fp = trim('' + (raw['client-fingerprint'] ?? ''));
	if (fp != '' && match(lc(fp), /^[a-z0-9_]+$/))
		node.fp = lc(fp);

	if (type(raw.alpn) == 'array' && length(raw.alpn) > 0)
		node.alpn = join(',', raw.alpn);
	else if (type(raw.alpn) == 'string' && trim(raw.alpn) != '')
		node.alpn = trim(raw.alpn);

	if (proto == 'anytls' || proto == 'hysteria2' || proto == 'trojan') {
		let pw = '' + (raw.password ?? '');
		if (pw == '')
			return null;
		node.password = pw;
	}
	else if (proto == 'vless') {
		let uuid = trim('' + (raw.uuid ?? ''));
		if (uuid == '')
			return null;
		node.uuid = uuid;
		let flow = trim('' + (raw.flow ?? ''));
		if (flow != '')
			node.flow = flow;
	}
	else if (proto == 'vmess') {
		let uuid = trim('' + (raw.uuid ?? ''));
		if (uuid == '')
			return null;
		node.uuid = uuid;
		node.security = trim('' + (raw.cipher ?? 'auto')) || 'auto';
		let aid_s = trim('' + (raw.alterId ?? raw.alter_id ?? '0'));
		node.alter_id = match(aid_s, /^[0-9]+$/) ? aid_s : '0';
	}
	else if (proto == 'shadowsocks') {
		let method = trim('' + (raw.cipher ?? raw.method ?? ''));
		let pw = '' + (raw.password ?? '');
		if (method == '' || pw == '')
			return null;
		node.method = method;
		node.password = pw;
		node.tls = '0';
		transport = '';
	}

	if (transport != '' && (proto == 'vless' || proto == 'trojan' || proto == 'vmess')) {
		node.transport = transport;
		let opts = null;
		if (transport == 'ws')
			opts = raw['ws-opts'];
		else if (transport == 'http')
			opts = raw['http-opts'];
		else if (transport == 'httpupgrade')
			opts = raw['ws-opts'];
		if (type(opts) == 'object') {
			let p = opts.path;
			if (type(p) == 'array' && length(p) > 0)
				p = p[0];
			if (type(p) == 'string' && trim(p) != '')
				node.ws_path = trim(p);
			let hdr = opts.headers;
			let h = null;
			if (type(hdr) == 'object')
				h = hdr.Host ?? hdr.host;
			if (h == null)
				h = opts.host;
			if (type(h) == 'array' && length(h) > 0)
				h = h[0];
			if (type(h) == 'string' && trim(h) != '')
				node.ws_host = trim(h);
		}
	}

	return node;
}

let input_path = ARGV[0];
let content = input_path ? fs.readfile(input_path) : fs.readfile('/dev/stdin');
if (content == null || length(trim(content)) == 0)
	fail('Empty Clash YAML input');
if (length(content) > MAX_BYTES)
	fail('Clash YAML input exceeds 256 KiB limit');

let raw_proxies = parse_proxies(content);
if (length(raw_proxies) == 0)
	fail('No entries found under proxies section');

let valid_nodes = [];
let skipped = 0;
for (let rp in raw_proxies) {
	let n = normalize_node(rp);
	if (n)
		push(valid_nodes, n);
	else
		skipped++;
}

if (length(valid_nodes) == 0) {
	out_json({
		code: 1,
		imported: 0,
		skipped: skipped,
		active_node_cleared: false,
		message: 'No compatible nodes found'
	});
	exit(1);
}

let ctx = cursor();
let prev_node_id = trim('' + (ctx.get('k2p_proxy', 'global', 'node') ?? ''));
let prev_node = (prev_node_id != '') ? ctx.get_all('k2p_proxy', prev_node_id) : null;
let prev_was_imported = (prev_node != null && prev_node.imported == '1');
let prev_remark = prev_node ? trim('' + (prev_node.remarks ?? '')) : '';
let prev_addr = prev_node ? sprintf('%s:%s', trim('' + (prev_node.server ?? '')), trim('' + (prev_node.port ?? ''))) : '';

// Delete only previously imported nodes; preserve manual nodes (imported != '1')
let to_delete = [];
ctx.foreach('k2p_proxy', 'node', function(s) {
	if (s.imported == '1')
		push(to_delete, s['.name']);
});
for (let sid in to_delete)
	ctx.delete('k2p_proxy', sid);

for (let n in valid_nodes) {
	let sid = ctx.add('k2p_proxy', 'node');
	for (let k in keys(n))
		ctx.set('k2p_proxy', sid, k, n[k]);
}

if (!ctx.commit('k2p_proxy'))
	fail('Failed to commit k2p_proxy config');

// Re-open committed config so anonymous section IDs reflect post-delete/commit offsets
let active_node_cleared = false;
let msg = sprintf('Imported %d nodes (skipped %d)', length(valid_nodes), skipped);
if (prev_was_imported) {
	let ctx2 = cursor();
	let by_remark = '';
	let by_addr = '';
	ctx2.foreach('k2p_proxy', 'node', function(s) {
		if (s.imported != '1')
			return;
		if (by_remark == '' && prev_remark != '' && trim('' + (s.remarks ?? '')) == prev_remark)
			by_remark = s['.name'];
		if (by_addr == '' && prev_addr != '' && sprintf('%s:%s', trim('' + (s.server ?? '')), trim('' + (s.port ?? ''))) == prev_addr)
			by_addr = s['.name'];
	});
	let restored_id = (by_remark != '') ? by_remark : by_addr;
	if (restored_id != '') {
		ctx2.set('k2p_proxy', 'global', 'node', restored_id);
	}
	else {
		ctx2.set('k2p_proxy', 'global', 'node', '');
		active_node_cleared = true;
		msg = 'Previous active node was removed, please re-select a node';
	}
	if (!ctx2.commit('k2p_proxy'))
		fail('Failed to commit k2p_proxy config');
}

out_json({
	code: 0,
	imported: length(valid_nodes),
	skipped: skipped,
	active_node_cleared: active_node_cleared,
	message: msg
});
