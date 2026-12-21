#!/usr/bin/ucode
// Generates sing-box 1.14.x JSON config, atomic nftables rules, and dnsmasq nftset config
// from UCI /etc/config/k2p_proxy with zero external runtime dependencies beyond fs/uci.
'use strict';

import * as fs from 'fs';
import { cursor } from 'uci';

const OUT_DIR = '/var/etc/k2p_proxy';
const CUSTOM_DOMAINS_FILE = '/etc/k2p_proxy/proxy_domains.txt';
const CN_V4_GZ_FILE = '/etc/k2p_proxy/cn_v4.txt.gz';
const CN_V4_NFT_FILE = '/var/etc/k2p_proxy/cn_v4.nft';
const PROXY_PORT = 1041;
const DNS_PORT = 15353;
const ROUTING_MARK = 255;
const DEFAULT_PROBE_URL = 'https://www.gstatic.com/generate_204';
const DEFAULT_FAILOVER_INTERVAL = '2m';
const DEFAULT_FAILOVER_TOLERANCE = 50;
const DEFAULT_FAILOVER_MAX_NODES = 6;

// Source for cn_v4.txt.gz: 17mon/china_ip_list (7456 merged China IPv4 CIDRs)
const CN_DIRECT_DOMAINS = [
	'cn', 'baidu.com', 'bdimg.com', 'bdstatic.com', 'baidubce.com',
	'qq.com', 'gtimg.cn', 'qpic.cn', 'wechat.com', 'wx.qq.com',
	'taobao.com', 'tmall.com', 'alicdn.com', 'alipay.com', 'aliyun.com',
	'aliyuncs.com', '1688.com', 'tbcache.com', 'jd.com', '360buyimg.com',
	'bilibili.com', 'hdslb.com', 'bilivideo.com', 'b23.tv', 'douyin.com',
	'bytedance.com', 'byteimg.com', 'toutiao.com', 'ixigua.com',
	'xiaohongshu.com', 'xhscdn.com', 'zhihu.com', 'zhimg.com',
	'weibo.com', 'sinaimg.cn', 'sina.com.cn', '163.com', '126.com',
	'126.net', 'netease.com', 'meituan.com', 'dianping.com',
	'pinduoduo.com', 'yangkeduo.com', 'ctrip.com', 'mi.com', 'xiaomi.com',
	'huawei.com', 'vmall.com', 'iqiyi.com', 'youku.com', 'mgtv.com',
	'kuaishou.com', 'csdn.net', 'gitee.com', 'sohu.com', 'sogou.com',
	'amap.com', 'autonavi.com', 'dingtalk.com', 'wps.cn', 'xunlei.com'
];

const DEFAULT_PROXY_DOMAINS = [
	'google.com', 'googleapis.com', 'gstatic.com', 'googlevideo.com',
	'googleusercontent.com', 'ggpht.com', 'youtube.com', 'ytimg.com',
	'youtu.be', 'gmail.com', 'github.com', 'githubusercontent.com',
	'githubassets.com', 'ghcr.io', 'openai.com', 'chatgpt.com',
	'oaistatic.com', 'oaiusercontent.com', 'anthropic.com', 'claude.ai',
	'x.com', 'twitter.com', 'twimg.com', 't.co',
	'telegram.org', 't.me', 'tdesktop.com', 'facebook.com',
	'fbcdn.net', 'instagram.com', 'cdninstagram.com', 'whatsapp.com',
	'reddit.com', 'redd.it', 'wikipedia.org', 'wikimedia.org',
	'netflix.com', 'nflxvideo.net', 'spotify.com', 'discord.com',
	'discordapp.com', 'discordapp.net', 'cloudflare.com', 'docker.io',
	'huggingface.co', 'npmjs.org', 'pypi.org', 'medium.com',
	'twitch.tv', 'v2ex.com', 'amazonaws.com'
];

const SUPPORTED_PROTOCOLS = {
	anytls: true,
	hysteria2: true,
	vless: true,
	trojan: true,
	vmess: true,
	shadowsocks: true
};

function fail(msg) {
	warn(sprintf('gen_config: %s\n', msg));
	exit(1);
}

function is_ipv4(s) {
	if (type(s) != 'string')
		return false;
	let m = match(s, /^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$/);
	if (!m)
		return false;
	for (let i = 1; i <= 4; i++) {
		let n = int(m[i]);
		if (n < 0 || n > 255)
			return false;
	}
	return true;
}

function is_valid_domain(d) {
	if (type(d) != 'string' || length(d) == 0 || length(d) > 253)
		return false;
	if (index(d, '.') < 0)
		return false;
	return match(d, /^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$/) != null &&
		index(d, '..') < 0;
}

function is_valid_host(s) {
	if (type(s) != 'string' || length(s) == 0 || length(s) > 253)
		return false;
	return is_ipv4(s) || is_valid_domain(lc(s));
}

function parse_port(val) {
	let s = trim('' + (val ?? ''));
	if (!match(s, /^[0-9]+$/))
		return 0;
	let p = int(s);
	return (p >= 1 && p <= 65535) ? p : 0;
}

function str_val(v, fallback) {
	if (v == null)
		return fallback ?? '';
	return trim('' + v);
}

function load_proxy_domains() {
	let seen = {};
	let out = [];
	let raw = fs.readfile(CUSTOM_DOMAINS_FILE);
	let src = (raw != null && length(trim(raw)) > 0)
		? split(raw, '\n')
		: DEFAULT_PROXY_DOMAINS;

	for (let line in src) {
		let d = lc(trim(replace(line, /\r$/, '')));
		if (d == '' || substr(d, 0, 1) == '#')
			continue;
		if (substr(d, 0, 2) == '*.')
			d = substr(d, 2);
		else if (substr(d, 0, 1) == '.')
			d = substr(d, 1);
		if (is_valid_domain(d) && !seen[d]) {
			seen[d] = true;
			push(out, d);
		}
	}

	if (length(out) == 0)
		fail('proxy domain list is empty');
	return out;
}

function build_tls(node, force_enabled, allow_utls) {
	let enabled = force_enabled || (str_val(node.tls, '0') == '1');
	if (!enabled)
		return null;

	let tls = { enabled: true };
	let sni = str_val(node.sni, '');
	if (sni != '')
		tls.server_name = sni;
	else if (!is_ipv4(node.server))
		tls.server_name = node.server;

	if (str_val(node.insecure, '0') == '1')
		tls.insecure = true;

	let alpn_raw = str_val(node.alpn, '');
	if (alpn_raw != '') {
		let alpn = [];
		for (let item in split(alpn_raw, ',')) {
			let a = trim(item);
			if (a != '' && match(a, /^[A-Za-z0-9.\/-]+$/))
				push(alpn, a);
		}
		if (length(alpn) > 0)
			tls.alpn = alpn;
	}

	if (allow_utls) {
		let fp = lc(str_val(node.fp, ''));
		if (fp != '' && match(fp, /^[a-z0-9_]+$/)) {
			tls.utls = {
				enabled: true,
				fingerprint: fp
			};
		}
	}

	return tls;
}

function build_transport(node) {
	let t = lc(str_val(node.transport, ''));
	if (t == '' || t == 'tcp')
		return null;

	let path = str_val(node.ws_path, '');
	let host = str_val(node.ws_host, '');

	if (t == 'ws') {
		let obj = { type: 'ws' };
		if (path != '')
			obj.path = path;
		if (host != '')
			obj.headers = { Host: host };
		return obj;
	}
	if (t == 'http') {
		let obj = { type: 'http' };
		if (path != '')
			obj.path = path;
		if (host != '')
			obj.host = [ host ];
		return obj;
	}
	if (t == 'httpupgrade') {
		let obj = { type: 'httpupgrade' };
		if (path != '')
			obj.path = path;
		if (host != '')
			obj.host = host;
		return obj;
	}

	fail(sprintf('unsupported transport: %s', t));
}

function build_outbound(node, tag) {
	let proto = lc(str_val(node.protocol, ''));
	if (!SUPPORTED_PROTOCOLS[proto])
		fail(sprintf('unsupported protocol: %s', proto));

	let server = str_val(node.server, '');
	if (!is_valid_host(server))
		fail(sprintf('invalid IPv4/domain server address: %s', server));

	let port = parse_port(node.port);
	if (port == 0)
		fail(sprintf('invalid server port: %s', str_val(node.port, '')));

	let ob = {
		type: proto,
		tag: tag || 'proxy',
		server: server,
		server_port: port,
		routing_mark: ROUTING_MARK
	};

	if (proto == 'anytls') {
		let pw = str_val(node.password, '');
		if (pw == '')
			fail('anytls node requires password');
		ob.password = pw;
		let tls = build_tls(node, str_val(node.tls, '1') != '0', true);
		if (tls)
			ob.tls = tls;
	}
	else if (proto == 'hysteria2') {
		let pw = str_val(node.password, '');
		if (pw == '')
			fail('hysteria2 node requires password');
		ob.password = pw;
		ob.tls = build_tls(node, true, false);
	}
	else if (proto == 'vless') {
		let uuid = str_val(node.uuid, '');
		if (uuid == '')
			fail('vless node requires uuid');
		ob.uuid = uuid;
		let flow = str_val(node.flow, '');
		if (flow != '' && lc(flow) != 'null' && flow != '~')
			ob.flow = flow;
		let tls = build_tls(node, false, true);
		if (tls)
			ob.tls = tls;
		let tr = build_transport(node);
		if (tr)
			ob.transport = tr;
	}
	else if (proto == 'trojan') {
		let pw = str_val(node.password, '');
		if (pw == '')
			fail('trojan node requires password');
		ob.password = pw;
		let tls = build_tls(node, str_val(node.tls, '1') != '0', true);
		if (tls)
			ob.tls = tls;
		let tr = build_transport(node);
		if (tr)
			ob.transport = tr;
	}
	else if (proto == 'vmess') {
		let uuid = str_val(node.uuid, '');
		if (uuid == '')
			fail('vmess node requires uuid');
		ob.uuid = uuid;
		ob.security = str_val(node.security, 'auto') || 'auto';
		let aid_s = str_val(node.alter_id, '0');
		ob.alter_id = match(aid_s, /^[0-9]+$/) ? int(aid_s) : 0;
		let tls = build_tls(node, false, true);
		if (tls)
			ob.tls = tls;
		let tr = build_transport(node);
		if (tr)
			ob.transport = tr;
	}
	else if (proto == 'shadowsocks') {
		let method = str_val(node.method, '');
		let pw = str_val(node.password, '');
		if (method == '' || pw == '')
			fail('shadowsocks node requires method and password');
		ob.method = method;
		ob.password = pw;
	}

	return ob;
}

function get_dnsmasq_confdir(ctx) {
	let confdir = null;
	ctx.foreach('dhcp', 'dnsmasq', function(s) {
		if (confdir != null)
			return;
		let raw = str_val(s.confdir, '');
		if (raw != '')
			confdir = split(raw, ',')[0];
		else
			confdir = sprintf('/tmp/dnsmasq.%s.d', s['.name']);
	});
	return confdir || '/tmp/dnsmasq.d';
}

function get_lan_ipv4(ctx) {
	let raw = str_val(ctx.get('network', 'lan', 'ipaddr'), '');
	if (raw == '')
		return '';
	let ip = split(raw, '/')[0];
	return is_ipv4(ip) ? ip : '';
}

function ensure_dir(path, mode) {
	let st = fs.stat(path);
	if (st && st.type == 'directory')
		return;
	let parts = split(path, '/');
	let cur = (substr(path, 0, 1) == '/') ? '' : '.';
	for (let p in parts) {
		if (p == '' || p == '.')
			continue;
		cur = (cur == '') ? ('/' + p) : (cur + '/' + p);
		let cst = fs.stat(cur);
		if (cst && cst.type == 'directory')
			continue;
		if (!fs.mkdir(cur, mode ?? 448))
			fail(sprintf('cannot create directory: %s', cur));
	}
}

function write_strict(path, content, mode) {
	if (!fs.writefile(path, content))
		fail(sprintf('cannot write file: %s', path));
	if (mode != null)
		fs.chmod(path, mode);
}

function build_outbound_safe(node, tag) {
	let proto = lc(str_val(node.protocol, ''));
	if (!SUPPORTED_PROTOCOLS[proto])
		return null;
	let server = str_val(node.server, '');
	if (!is_valid_host(server))
		return null;
	let port = parse_port(node.port);
	if (port == 0)
		return null;

	let ob = {
		type: proto,
		tag: tag,
		server: server,
		server_port: port,
		routing_mark: ROUTING_MARK
	};

	if (proto == 'anytls') {
		let pw = str_val(node.password, '');
		if (pw == '')
			return null;
		ob.password = pw;
		let tls = build_tls(node, str_val(node.tls, '1') != '0', true);
		if (tls)
			ob.tls = tls;
	}
	else if (proto == 'hysteria2') {
		let pw = str_val(node.password, '');
		if (pw == '')
			return null;
		ob.password = pw;
		ob.tls = build_tls(node, true, false);
	}
	else if (proto == 'vless') {
		let uuid = str_val(node.uuid, '');
		if (uuid == '')
			return null;
		ob.uuid = uuid;
		let flow = str_val(node.flow, '');
		if (flow != '' && lc(flow) != 'null' && flow != '~')
			ob.flow = flow;
		let tls = build_tls(node, false, true);
		if (tls)
			ob.tls = tls;
		let t = lc(str_val(node.transport, ''));
		if (t != '' && t != 'tcp' && t != 'ws' && t != 'http' && t != 'httpupgrade')
			return null;
		let tr = build_transport(node);
		if (tr)
			ob.transport = tr;
	}
	else if (proto == 'trojan') {
		let pw = str_val(node.password, '');
		if (pw == '')
			return null;
		ob.password = pw;
		let tls = build_tls(node, str_val(node.tls, '1') != '0', true);
		if (tls)
			ob.tls = tls;
		let t = lc(str_val(node.transport, ''));
		if (t != '' && t != 'tcp' && t != 'ws' && t != 'http' && t != 'httpupgrade')
			return null;
		let tr = build_transport(node);
		if (tr)
			ob.transport = tr;
	}
	else if (proto == 'vmess') {
		let uuid = str_val(node.uuid, '');
		if (uuid == '')
			return null;
		ob.uuid = uuid;
		ob.security = str_val(node.security, 'auto') || 'auto';
		let aid_s = str_val(node.alter_id, '0');
		ob.alter_id = match(aid_s, /^[0-9]+$/) ? int(aid_s) : 0;
		let tls = build_tls(node, false, true);
		if (tls)
			ob.tls = tls;
		let t = lc(str_val(node.transport, ''));
		if (t != '' && t != 'tcp' && t != 'ws' && t != 'http' && t != 'httpupgrade')
			return null;
		let tr = build_transport(node);
		if (tr)
			ob.transport = tr;
	}
	else if (proto == 'shadowsocks') {
		let method = str_val(node.method, '');
		let pw = str_val(node.password, '');
		if (method == '' || pw == '')
			return null;
		ob.method = method;
		ob.password = pw;
	}

	return ob;
}

let ctx = cursor();
let global = ctx.get_all('k2p_proxy', 'global');
if (!global)
	fail('missing UCI section k2p_proxy.global');

let auto_failover = (str_val(global.auto_failover, '1') == '1');
let failover_interval = str_val(global.failover_interval, DEFAULT_FAILOVER_INTERVAL);
if (!match(failover_interval, /^[1-9][0-9]*[smh]$/))
	failover_interval = DEFAULT_FAILOVER_INTERVAL;

let tol_s = str_val(global.failover_tolerance, '' + DEFAULT_FAILOVER_TOLERANCE);
let failover_tolerance = match(tol_s, /^[0-9]+$/) ? int(tol_s) : DEFAULT_FAILOVER_TOLERANCE;
if (failover_tolerance < 0)
	failover_tolerance = 0;
if (failover_tolerance > 1000)
	failover_tolerance = 1000;

let max_s = str_val(global.failover_max_nodes, '' + DEFAULT_FAILOVER_MAX_NODES);
let failover_max_nodes = match(max_s, /^[0-9]+$/) ? int(max_s) : DEFAULT_FAILOVER_MAX_NODES;
if (failover_max_nodes > 64)
	failover_max_nodes = 64;

let node_id = str_val(global.node, '');
let primary_node = null;
if (node_id != '') {
	let cand = ctx.get_all('k2p_proxy', node_id);
	if (cand && cand['.type'] == 'node')
		primary_node = cand;
	else if (!auto_failover)
		fail(sprintf('active node section not found: %s', node_id));
}
else if (!auto_failover) {
	fail('no active node selected in k2p_proxy.global.node');
}

let proxy_mode = lc(str_val(global.proxy_mode, 'chnroute'));
if (proxy_mode != 'global' && proxy_mode != 'gfw' && proxy_mode != 'domain_list' && proxy_mode != 'chnroute')
	fail(sprintf('invalid proxy_mode: %s', proxy_mode));

let direct_dns = str_val(global.direct_dns, '223.5.5.5');
let remote_dns = str_val(global.remote_dns, '1.1.1.1');
if (!is_ipv4(direct_dns))
	fail(sprintf('invalid direct_dns IPv4: %s', direct_dns));
if (!is_ipv4(remote_dns))
	fail(sprintf('invalid remote_dns IPv4: %s', remote_dns));

let udp_enabled = (str_val(global.udp_enabled, '1') == '1');
let bypass_lan = (str_val(global.bypass_lan, '1') == '1');
let is_global = (proxy_mode == 'global');
let is_chnroute = (proxy_mode == 'chnroute');
let use_proxy_set = (!is_global && !is_chnroute);

let proxy_outbounds = [];
let candidate_ids = [];
let candidate_domains = [];
let candidate_ips = [];
let seen_domain = {};
let seen_ip = {};

function track_server(srv) {
	if (is_ipv4(srv)) {
		if (!seen_ip[srv]) {
			seen_ip[srv] = true;
			push(candidate_ips, srv);
		}
	}
	else {
		let d = lc(srv);
		if (is_valid_domain(d) && !seen_domain[d]) {
			seen_domain[d] = true;
			push(candidate_domains, d);
		}
	}
}

let use_urltest = false;
if (!auto_failover) {
	let ob = build_outbound(primary_node, 'proxy');
	push(proxy_outbounds, ob);
	push(candidate_ids, node_id);
	track_server(ob.server);
}
else {
	let raw_candidates = [];
	if (primary_node)
		push(raw_candidates, primary_node);
	ctx.foreach('k2p_proxy', 'node', function(s) {
		if (primary_node && s['.name'] == primary_node['.name'])
			return;
		push(raw_candidates, s);
	});

	let idx = 0;
	for (let cn in raw_candidates) {
		if (failover_max_nodes > 0 && length(proxy_outbounds) >= failover_max_nodes)
			break;
		let ob = build_outbound_safe(cn, sprintf('node_%d', idx));
		if (!ob)
			continue;
		push(proxy_outbounds, ob);
		push(candidate_ids, cn['.name']);
		track_server(ob.server);
		idx++;
	}

	if (length(proxy_outbounds) == 0)
		fail('no valid proxy nodes found in k2p_proxy');

	if (length(proxy_outbounds) == 1) {
		proxy_outbounds[0].tag = 'proxy';
	}
	else {
		use_urltest = true;
		let member_tags = [];
		for (let ob in proxy_outbounds)
			push(member_tags, ob.tag);
		unshift(proxy_outbounds, {
			type: 'urltest',
			tag: 'proxy',
			outbounds: member_tags,
			url: DEFAULT_PROBE_URL,
			interval: failover_interval,
			tolerance: failover_tolerance,
			idle_timeout: '30m',
			interrupt_exist_connections: false
		});
	}
}

let node_server = length(candidate_domains) > 0
	? candidate_domains[0]
	: (length(candidate_ips) > 0 ? candidate_ips[0] : '');
let node_is_ip = (length(candidate_domains) == 0 && length(candidate_ips) > 0);
let domains = use_proxy_set ? load_proxy_domains() : [];

// Build sing-box 1.14.x config
let dns_rules = [];
if (length(candidate_domains) > 0) {
	push(dns_rules, {
		action: 'route',
		domain: candidate_domains,
		server: 'direct_dns'
	});
}
if (is_chnroute) {
	push(dns_rules, {
		action: 'route',
		domain_suffix: CN_DIRECT_DOMAINS,
		server: 'direct_dns'
	});
}
else if (use_proxy_set) {
	push(dns_rules, {
		action: 'route',
		domain_suffix: domains,
		server: 'remote_dns'
	});
}

let inbounds = [
	{
		type: 'redirect',
		tag: 'redirect_tcp',
		listen: '0.0.0.0',
		listen_port: PROXY_PORT
	}
];
if (udp_enabled) {
	push(inbounds, {
		type: 'tproxy',
		tag: 'tproxy_udp',
		listen: '0.0.0.0',
		listen_port: PROXY_PORT,
		network: 'udp'
	});
}
push(inbounds, {
	type: 'direct',
	tag: 'dns_in',
	listen: '127.0.0.1',
	listen_port: DNS_PORT
});

let all_outbounds = [];
for (let ob in proxy_outbounds)
	push(all_outbounds, ob);
push(all_outbounds, {
	type: 'direct',
	tag: 'direct',
	routing_mark: ROUTING_MARK
});

let sb_config = {
	log: {
		level: 'warn',
		timestamp: true
	},
	dns: {
		servers: [
			{
				type: 'udp',
				tag: 'direct_dns',
				server: direct_dns,
				server_port: 53,
				routing_mark: ROUTING_MARK
			},
			{
				type: 'tcp',
				tag: 'remote_dns',
				server: remote_dns,
				server_port: 53,
				detour: 'proxy'
			}
		],
		rules: dns_rules,
		final: (is_global || is_chnroute) ? 'remote_dns' : 'direct_dns',
		strategy: 'ipv4_only'
	},
	inbounds: inbounds,
	outbounds: all_outbounds,
	route: {
		default_domain_resolver: 'direct_dns',
		rules: [
			{
				inbound: [ 'dns_in' ],
				action: 'hijack-dns'
			},
			{
				inbound: udp_enabled ? [ 'redirect_tcp', 'tproxy_udp' ] : [ 'redirect_tcp' ],
				action: 'sniff',
				timeout: '300ms'
			},
			{
				ip_is_private: true,
				outbound: 'direct'
			}
		],
		final: 'proxy'
	}
};

// Build atomic nftables ruleset
let bypass_elems = [
	'0.0.0.0/8',
	'127.0.0.0/8',
	'169.254.0.0/16',
	'224.0.0.0/4',
	'240.0.0.0/4',
	'255.255.255.255/32'
];
if (bypass_lan) {
	for (let cidr in [
		'10.0.0.0/8', '100.64.0.0/10', '172.16.0.0/12',
		'192.0.0.0/24', '192.0.2.0/24', '192.168.0.0/16',
		'198.18.0.0/15', '198.51.100.0/24', '203.0.113.0/24'
	])
		push(bypass_elems, cidr);
}
else {
	let lan_ip = get_lan_ipv4(ctx);
	if (lan_ip != '')
		push(bypass_elems, lan_ip);
}
push(bypass_elems, direct_dns);
for (let ip in candidate_ips)
	push(bypass_elems, ip);

let dedup_bypass = [];
let seen_bypass = {};
for (let e in bypass_elems) {
	if (!seen_bypass[e]) {
		seen_bypass[e] = true;
		push(dedup_bypass, e);
	}
}

let tcp_action = use_proxy_set
	? sprintf('ip daddr @proxy_v4 meta l4proto tcp redirect to :%d', PROXY_PORT)
	: sprintf('meta l4proto tcp redirect to :%d', PROXY_PORT);
let udp_action = use_proxy_set
	? sprintf('ip daddr @proxy_v4 meta l4proto udp tproxy ip to 127.0.0.1:%d meta mark set 0x1 accept', PROXY_PORT)
	: sprintf('meta l4proto udp tproxy ip to 127.0.0.1:%d meta mark set 0x1 accept', PROXY_PORT);

let nft_lines = [
	'table inet k2p_proxy {',
	'\tset bypass_v4 {',
	'\t\ttype ipv4_addr',
	'\t\tflags interval',
	'\t\tauto-merge',
	sprintf('\t\telements = { %s }', join(', ', dedup_bypass)),
	'\t}'
];
if (is_chnroute) {
	push(nft_lines, sprintf('\tinclude "%s"', CN_V4_NFT_FILE));
}
if (use_proxy_set) {
	push(nft_lines,
		'\tset proxy_v4 {',
		'\t\ttype ipv4_addr',
		'\t\tflags timeout',
		'\t\ttimeout 24h',
		'\t}'
	);
}
let cn_return_line = is_chnroute ? '\t\tip daddr @cn_v4 return' : null;
push(nft_lines,
	'\tchain prerouting_tcp {',
	'\t\ttype nat hook prerouting priority dstnat - 5; policy accept;',
	'\t\tmeta nfproto != ipv4 return',
	'\t\tiifname != "br-lan" return',
	'\t\tmeta mark & 0xff == 0xff return',
	'\t\tip daddr @bypass_v4 return'
);
if (cn_return_line)
	push(nft_lines, cn_return_line);
push(nft_lines,
	'\t\ttcp dport 53 return',
	'\t\t' + tcp_action,
	'\t}'
);
if (udp_enabled) {
	push(nft_lines,
		'\tchain prerouting_udp {',
		'\t\ttype filter hook prerouting priority mangle; policy accept;',
		'\t\tmeta nfproto != ipv4 return',
		'\t\tiifname != "br-lan" return',
		'\t\tmeta mark & 0xff == 0xff return',
		'\t\tip daddr @bypass_v4 return'
	);
	if (cn_return_line)
		push(nft_lines, cn_return_line);
	push(nft_lines,
		'\t\tudp dport { 53, 67, 68 } return',
		'\t\t' + udp_action,
		'\t}'
	);
}
push(nft_lines,
	'\tchain output_tcp {',
	'\t\ttype nat hook output priority -100; policy accept;',
	'\t\tmeta nfproto != ipv4 return',
	'\t\tmeta mark & 0xff == 0xff return',
	'\t\tip daddr @bypass_v4 return'
);
if (cn_return_line)
	push(nft_lines, cn_return_line);
push(nft_lines,
	'\t\ttcp dport 53 return',
	'\t\t' + tcp_action,
	'\t}',
	'}'
);

// Build dnsmasq-full nftset/forward config
let dnsmasq_dir = get_dnsmasq_confdir(ctx);
let dnsmasq_conf_path = sprintf('%s/k2p_proxy.conf', dnsmasq_dir);
let dm_lines = [];
if (is_global) {
	push(dm_lines,
		'# Generated by k2p_proxy (global mode)',
		'no-resolv',
		sprintf('server=127.0.0.1#%d', DNS_PORT)
	);
	for (let d in candidate_domains)
		push(dm_lines, sprintf('server=/%s/%s', d, direct_dns));
}
else if (is_chnroute) {
	push(dm_lines,
		'# Generated by k2p_proxy (chnroute: direct CN / proxy all overseas)',
		'no-resolv',
		sprintf('server=127.0.0.1#%d', DNS_PORT)
	);
	for (let d in candidate_domains)
		push(dm_lines, sprintf('server=/%s/%s', d, direct_dns));
	for (let d in CN_DIRECT_DOMAINS)
		push(dm_lines, sprintf('server=/%s/%s', d, direct_dns));
}
else {
	push(dm_lines, '# Generated by k2p_proxy (gfw/domain_list nftset mode)');
	for (let d in candidate_domains)
		push(dm_lines, sprintf('server=/%s/%s', d, direct_dns));
	for (let d in domains) {
		push(dm_lines, sprintf('server=/%s/127.0.0.1#%d', d, DNS_PORT));
		push(dm_lines, sprintf('nftset=/%s/4#inet#k2p_proxy#proxy_v4', d));
	}
}

ensure_dir(OUT_DIR, 448);
ensure_dir(dnsmasq_dir, 493);

if (is_chnroute) {
	let st = fs.stat(CN_V4_GZ_FILE);
	if (!st || st.type != 'file')
		fail(sprintf('missing China IPv4 list: %s', CN_V4_GZ_FILE));
}

write_strict(OUT_DIR + '/sing-box.json', sprintf('%.2J\n', sb_config), 384);
write_strict(OUT_DIR + '/rules.nft', join('\n', nft_lines) + '\n', 384);
write_strict(OUT_DIR + '/dnsmasq_conf.path', dnsmasq_conf_path + '\n', 384);
write_strict(OUT_DIR + '/node_server.txt', node_server + '\n', 384);
write_strict(OUT_DIR + '/node_servers.txt', (length(candidate_domains) > 0 ? join('\n', candidate_domains) + '\n' : ''), 384);
write_strict(OUT_DIR + '/direct_dns.txt', direct_dns + '\n', 384);
write_strict(OUT_DIR + '/udp_enabled.txt', (udp_enabled ? '1' : '0') + '\n', 384);
write_strict(OUT_DIR + '/proxy_mode.txt', proxy_mode + '\n', 384);
write_strict(dnsmasq_conf_path, join('\n', dm_lines) + '\n', 420);

printf('%.2J\n', {
	code: 0,
	node: length(candidate_ids) > 0 ? candidate_ids[0] : node_id,
	auto_failover: use_urltest,
	candidate_count: length(candidate_ids),
	server: node_server,
	server_domains: length(candidate_domains),
	server_is_ip: node_is_ip,
	proxy_mode: proxy_mode,
	udp_enabled: udp_enabled,
	dnsmasq_conf: dnsmasq_conf_path,
	domains: length(domains)
});
