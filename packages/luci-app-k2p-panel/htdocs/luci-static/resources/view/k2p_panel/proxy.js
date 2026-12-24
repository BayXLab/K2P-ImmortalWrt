'use strict';
'require view';
'require form';
'require uci';
'require rpc';
'require ui';

var callImportClash = rpc.declare({
	object: 'luci.k2p_panel',
	method: 'import_clash',
	params: ['content'],
	expect: {}
});

var callImportUrl = rpc.declare({
	object: 'luci.k2p_panel',
	method: 'import_url',
	params: ['url'],
	expect: {}
});

var callUpdateSub = rpc.declare({
	object: 'luci.k2p_panel',
	method: 'update_sub',
	params: ['url'],
	expect: {}
});

function showImportResult(res) {
	var ok = res && res.code === 0;
	if (ok) {
		var text = _('Imported %d nodes (skipped %d)').format(
			Number(res.imported) || 0,
			Number(res.skipped) || 0
		);
		if (res.reloaded === true)
			text += ' · ' + _('Proxy service reloaded');
		ui.addNotification(null, E('p', {}, text), 'info');
		if (res.active_node_cleared === true) {
			ui.addNotification(null, E('p', {}, _('Previous active node was removed, please re-select a node')), 'warning');
		}
		return true;
	}
	var errText = (res && res.message) ? _(res.message) : _('Import failed');
	ui.addNotification(null, E('p', {}, errText), 'warning');
	return false;
}

return view.extend({
	load: function() {
		return uci.load('k2p_proxy');
	},

	handleImportYaml: function(textarea, ev) {
		var btn = ev && ev.currentTarget;
		var content = textarea ? textarea.value : '';
		if (!content.trim()) {
			ui.addNotification(null, E('p', {}, _('YAML content is empty')), 'warning');
			return;
		}
		if (btn) btn.disabled = true;

		return callImportClash(content).then(function(res) {
			if (showImportResult(res)) {
				textarea.value = '';
				window.setTimeout(function() { window.location.reload(); }, res.active_node_cleared === true ? 2500 : 800);
			}
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		}).then(function() {
			if (btn) btn.disabled = false;
		});
	},

	handleImportUrl: function(input, ev) {
		var btn = ev && ev.currentTarget;
		var url = input ? input.value.trim() : '';
		if (!/^https?:\/\/\S+$/i.test(url)) {
			ui.addNotification(null, E('p', {}, _('Only http:// and https:// URLs are allowed')), 'warning');
			return;
		}
		if (btn) btn.disabled = true;

		return callImportUrl(url).then(function(res) {
			if (showImportResult(res)) {
				input.value = '';
				window.setTimeout(function() { window.location.reload(); }, res.active_node_cleared === true ? 2500 : 800);
			}
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		}).then(function() {
			if (btn) btn.disabled = false;
		});
	},

	handleUpdateSavedSub: function(ev) {
		var btn = ev && ev.currentTarget;
		if (btn) btn.disabled = true;

		return callUpdateSub('').then(function(res) {
			if (showImportResult(res)) {
				window.setTimeout(function() { window.location.reload(); }, res.active_node_cleared === true ? 2500 : 1000);
			}
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		}).then(function() {
			if (btn) btn.disabled = false;
		});
	},

	render: function() {
		var m, s, o;

		m = new form.Map('k2p_proxy', _('Transparent Proxy'),
			_('Configure the native sing-box transparent proxy stored in /etc/config/k2p_proxy. Saving & Applying automatically triggers /etc/init.d/k2p_proxy reload.'));

		/* Global section */
		s = m.section(form.NamedSection, 'global', 'global', _('Global Settings'));
		s.anonymous = false;
		s.addremove = false;

		o = s.option(form.Flag, 'enabled', _('Enable Proxy'));
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.ListValue, 'node', _('Preferred / Active Node'));
		o.value('', _('-- Auto (Fastest Available) --'));
		uci.sections('k2p_proxy', 'node', function(sec) {
			var label = '[' + (sec.protocol || '?') + '] ' + (sec.remarks || sec['.name']);
			o.value(sec['.name'], label);
		});
		o.default = '';
		o.rmempty = true;

		o = s.option(form.Flag, 'auto_failover', _('Auto Failover (urltest)'),
			_('Automatically probe candidate nodes and switch to the lowest-latency healthy route when the active node fails.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.ListValue, 'failover_interval', _('Failover Probe Interval'));
		o.value('1m', '1 min');
		o.value('2m', '2 min');
		o.value('3m', '3 min');
		o.value('5m', '5 min');
		o.value('10m', '10 min');
		o.value('15m', '15 min');
		o.value('30m', '30 min');
		o.default = '2m';
		o.depends('auto_failover', '1');
		o.rmempty = false;

		o = s.option(form.Value, 'failover_tolerance', _('Latency Tolerance (ms)'));
		o.datatype = 'and(uinteger,range(0,1000))';
		o.default = '50';
		o.depends('auto_failover', '1');
		o.rmempty = false;

		o = s.option(form.ListValue, 'failover_max_nodes', _('Max Failover Nodes'),
			_('Limits concurrent probe memory usage on 128 MiB RAM routers.'));
		o.value('6', '6');
		o.value('12', '12');
		o.value('16', '16');
		o.value('24', '24');
		o.value('32', '32');
		o.value('0', _('All'));
		o.default = '6';
		o.depends('auto_failover', '1');
		o.rmempty = false;

		o = s.option(form.Value, 'sub_url', _('Saved Subscription URL'),
			_('Used by scheduled auto-update and the Update Now button. Stored locally in /etc/config/k2p_proxy.'));
		o.password = true;
		o.maxlength = 2048;
		o.placeholder = 'https://example.com/sub.yaml';
		o.rmempty = true;

		o = s.option(form.Flag, 'sub_auto_update', _('Auto Update Subscription'),
			_('Uses built-in cron to refresh nodes periodically and reloads proxy only on success.'));
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.Value, 'sub_interval_hours', _('Update Interval (Hours)'),
			_('Values above 24 hours are rounded up to whole days.'));
		o.datatype = 'and(uinteger,range(1,168))';
		o.default = '24';
		o.depends('sub_auto_update', '1');
		o.rmempty = false;

		o = s.option(form.ListValue, 'proxy_mode', _('Proxy Mode'));
		o.value('chnroute', _('Bypass Mainland China (All Overseas)'));
		o.value('gfw', _('Domain List (GFW / Direct CN)'));
		o.value('global', _('Global Proxy'));
		o.default = 'chnroute';
		o.rmempty = false;

		o = s.option(form.Value, 'direct_dns', _('Direct DNS'));
		o.datatype = 'ip4addr';
		o.default = '223.5.5.5';
		o.rmempty = false;

		o = s.option(form.Value, 'remote_dns', _('Remote DNS'));
		o.datatype = 'ip4addr';
		o.default = '1.1.1.1';
		o.rmempty = false;

		o = s.option(form.Flag, 'udp_enabled', _('Enable UDP TPROXY'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Flag, 'bypass_lan', _('Bypass LAN & Private IPs'));
		o.default = '1';
		o.rmempty = false;

		/* Nodes GridSection */
		s = m.section(form.GridSection, 'node', _('Proxy Nodes'));
		s.addremove = true;
		s.anonymous = true;
		s.sortable = false;
		s.modaltitle = _('Edit Proxy Node');

		o = s.option(form.Value, 'remarks', _('Remarks'));
		o.maxlength = 64;
		o.rmempty = false;

		o = s.option(form.ListValue, 'protocol', _('Protocol'));
		o.value('anytls', 'AnyTLS');
		o.value('hysteria2', 'Hysteria2');
		o.value('vless', 'VLESS');
		o.value('trojan', 'Trojan');
		o.value('vmess', 'VMess');
		o.value('shadowsocks', 'Shadowsocks');
		o.default = 'anytls';
		o.rmempty = false;

		o = s.option(form.Value, 'server', _('Server'));
		o.datatype = 'host';
		o.rmempty = false;

		o = s.option(form.Value, 'port', _('Port'));
		o.datatype = 'port';
		o.default = '443';
		o.rmempty = false;

		o = s.option(form.Flag, 'tls', _('TLS'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.ListValue, 'fp', _('uTLS Fingerprint'));
		o.value('', _('Default'));
		o.value('chrome', 'chrome');
		o.value('firefox', 'firefox');
		o.value('safari', 'safari');
		o.value('edge', 'edge');
		o.value('ios', 'ios');
		o.value('android', 'android');
		o.value('random', 'random');
		o.default = '';
		o.rmempty = true;

		o = s.option(form.Flag, 'insecure', _('Skip Cert Verify'));
		o.default = '0';
		o.rmempty = false;

		/* Modal-only protocol & transport options */
		o = s.option(form.Value, 'password', _('Password'));
		o.modalonly = true;
		o.password = true;
		o.depends('protocol', 'anytls');
		o.depends('protocol', 'hysteria2');
		o.depends('protocol', 'trojan');
		o.depends('protocol', 'shadowsocks');

		o = s.option(form.Value, 'uuid', _('UUID'));
		o.modalonly = true;
		o.depends('protocol', 'vless');
		o.depends('protocol', 'vmess');

		o = s.option(form.Value, 'method', _('Cipher'));
		o.modalonly = true;
		o.value('aes-128-gcm', 'aes-128-gcm');
		o.value('aes-256-gcm', 'aes-256-gcm');
		o.value('chacha20-ietf-poly1305', 'chacha20-ietf-poly1305');
		o.value('2022-blake3-aes-128-gcm', '2022-blake3-aes-128-gcm');
		o.value('2022-blake3-aes-256-gcm', '2022-blake3-aes-256-gcm');
		o.value('2022-blake3-chacha20-poly1305', '2022-blake3-chacha20-poly1305');
		o.depends('protocol', 'shadowsocks');

		o = s.option(form.ListValue, 'flow', _('Flow'));
		o.modalonly = true;
		o.value('', _('Default'));
		o.value('xtls-rprx-vision', 'xtls-rprx-vision');
		o.depends('protocol', 'vless');

		o = s.option(form.ListValue, 'security', _('Security'));
		o.modalonly = true;
		o.value('auto', 'auto');
		o.value('aes-128-gcm', 'aes-128-gcm');
		o.value('chacha20-poly1305', 'chacha20-poly1305');
		o.value('none', 'none');
		o.value('zero', 'zero');
		o.default = 'auto';
		o.depends('protocol', 'vmess');

		o = s.option(form.Value, 'alter_id', _('Alter ID'));
		o.modalonly = true;
		o.datatype = 'uinteger';
		o.default = '0';
		o.depends('protocol', 'vmess');

		o = s.option(form.Value, 'sni', _('SNI'));
		o.modalonly = true;
		o.datatype = 'hostname';
		o.depends('tls', '1');

		o = s.option(form.Value, 'alpn', _('ALPN'));
		o.modalonly = true;
		o.placeholder = 'h2,http/1.1';
		o.depends('tls', '1');

		o = s.option(form.ListValue, 'transport', _('Transport'));
		o.modalonly = true;
		o.value('', _('TCP / Default'));
		o.value('ws', 'WebSocket');
		o.value('http', 'HTTP');
		o.value('httpupgrade', 'HTTPUpgrade');
		o.depends('protocol', 'vless');
		o.depends('protocol', 'trojan');
		o.depends('protocol', 'vmess');

		o = s.option(form.Value, 'ws_path', _('Transport Path'));
		o.modalonly = true;
		o.placeholder = '/';
		o.depends('transport', 'ws');
		o.depends('transport', 'http');
		o.depends('transport', 'httpupgrade');

		o = s.option(form.Value, 'ws_host', _('Transport Host'));
		o.modalonly = true;
		o.placeholder = 'example.com';
		o.depends('transport', 'ws');
		o.depends('transport', 'http');
		o.depends('transport', 'httpupgrade');

		/* Clash YAML / Subscription Import section */
		var yamlArea = E('textarea', {
			'id': 'k2p-clash-yaml',
			'class': 'cbi-input-textarea',
			'rows': 6,
			'style': 'width:100%;font-family:monospace;',
			'placeholder': 'proxies:\n  - { name: MyNode, type: vless, server: example.com, port: 443 }'
		});

		var urlInput = E('input', {
			'id': 'k2p-clash-url',
			'type': 'url',
			'class': 'cbi-input-text',
			'style': 'flex:1;min-width:220px;',
			'maxlength': 2048,
			'placeholder': 'https://example.com/sub.yaml'
		});

		var lastUpdate = uci.get('k2p_proxy', 'global', 'sub_last_update') || '';
		var rawLastStatus = uci.get('k2p_proxy', 'global', 'sub_last_status') || '';
		var impMatch = /^Imported ([0-9]+) nodes \(skipped ([0-9]+)\)$/.exec(rawLastStatus);
		var lastStatus = impMatch
			? _('Imported %d nodes (skipped %d)').format(Number(impMatch[1]), Number(impMatch[2]))
			: (rawLastStatus ? _(rawLastStatus) : '');
		var savedSubStatus = lastUpdate
			? lastUpdate + (lastStatus ? ' (' + lastStatus + ')' : '')
			: (lastStatus || _('Never updated'));

		var importSection = E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('Import Clash Nodes')),
			E('div', { 'class': 'cbi-section-descr' },
				_('Replaces previously imported nodes without affecting manually added nodes.')),
			E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, _('Saved Subscription Status')),
				E('div', { 'class': 'cbi-value-field', 'style': 'display:flex;gap:10px;flex-wrap:wrap;align-items:center;' }, [
					E('span', {}, savedSubStatus),
					E('button', {
						'class': 'btn cbi-button cbi-button-apply',
						'click': ui.createHandlerFn(this, 'handleUpdateSavedSub')
					}, _('Update Saved Subscription Now'))
				])
			]),
			E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, _('Paste Clash YAML')),
				E('div', { 'class': 'cbi-value-field' }, [
					yamlArea,
					E('div', { 'style': 'margin-top:8px;' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-apply',
							'click': ui.createHandlerFn(this, 'handleImportYaml', yamlArea)
						}, _('Import YAML'))
					])
				])
			]),
			E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, _('One-time Subscription URL')),
				E('div', { 'class': 'cbi-value-field', 'style': 'display:flex;gap:8px;flex-wrap:wrap;align-items:center;' }, [
					urlInput,
					E('button', {
						'class': 'btn cbi-button cbi-button-action',
						'click': ui.createHandlerFn(this, 'handleImportUrl', urlInput)
					}, _('Fetch & Import'))
				])
			])
		]);

		return m.render().then(function(mapEl) {
			return E('div', {}, [mapEl, importSection]);
		});
	}
});
