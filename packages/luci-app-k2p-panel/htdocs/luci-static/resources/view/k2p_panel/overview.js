'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';

var callStatus = rpc.declare({
	object: 'luci.k2p_panel',
	method: 'status',
	expect: {}
});

var callRunAction = rpc.declare({
	object: 'luci.k2p_panel',
	method: 'run_action',
	params: ['action'],
	expect: {}
});

function formatMiB(kb) {
	if (!kb || kb <= 0) return '0.0 ' + _('MiB');
	return (kb / 1024).toFixed(1) + ' ' + _('MiB');
}

function formatUptime(sec) {
	sec = Number(sec) || 0;
	var d = Math.floor(sec / 86400);
	var h = Math.floor((sec % 86400) / 3600);
	var m = Math.floor((sec % 3600) / 60);
	return (d > 0 ? d + _('d') + ' ' : '') + h + _('h') + ' ' + m + _('m');
}

function clampInterval(val) {
	var n = Number(val);
	if (!isFinite(n) || Math.floor(n) !== n) return 5;
	return Math.max(2, Math.min(60, n));
}

function renderProxyStatus(data) {
	var running = data.singbox_running === true || Number(data.proxy_running) === 1;

	if (!running) {
		return E('span', {
			'style': 'color:var(--error-color-high,#c62828);font-weight:bold'
		}, _('Stopped'));
	}

	var label = data.singbox_running === true ? _('Running') + ' (sing-box)' : _('Running');

	return E('span', {
		'style': 'color:var(--success-color-high,#2e7d32);font-weight:bold'
	}, label);
}

function formatProxyMode(data) {
	var mode = data.proxy_mode || '';
	var label;
	if (mode === 'global')
		label = _('Global Proxy');
	else if (mode === 'chnroute')
		label = _('Bypass Mainland China (All Overseas)');
	else if (mode === 'gfw' || mode === 'domain_list')
		label = _('Domain List (GFW / Direct CN)');
	else
		label = mode || '-';

	if (data.proxy_enabled !== undefined && Number(data.proxy_enabled) !== 1)
		label += ' (' + _('Disabled') + ')';

	return label;
}

function formatActiveNode(data) {
	var auto = Number(data.auto_failover) === 1;
	var count = Number(data.failover_pool_count != null ? data.failover_pool_count : data.node_count) || 0;
	var total = Number(data.node_count) || count;
	var remark = data.active_node_remark || '';
	if (auto && total >= 2) {
		var label = (count < total)
			? _('Auto Failover (%d/%d nodes)').format(count, total)
			: _('Auto Failover (%d nodes)').format(total);
		return remark ? label + ' · ' + _('Prefer') + ': ' + remark : label;
	}
	return remark || '-';
}

function formatSubStatusText(raw) {
	if (!raw) return '';
	var m = /^Imported ([0-9]+) nodes \(skipped ([0-9]+)\)$/.exec(raw);
	if (m)
		return _('Imported %d nodes (skipped %d)').format(Number(m[1]), Number(m[2]));
	return _(raw);
}

function formatSubStatus(data) {
	var mode = Number(data.sub_auto_update) === 1 ? _('Auto') : _('Manual');
	var ts = data.sub_last_update || '';
	var st = formatSubStatusText(data.sub_last_status || '');
	if (!ts && !st)
		return mode;
	var detail = ts ? ts + (st ? ' (' + st + ')' : '') : st;
	return detail + ' · ' + mode;
}

function renderStatusTable(data) {
	var memTotal = data.mem_total_kb || 0;
	var memAvail = data.mem_avail_kb || 0;
	var memUsed = Math.max(0, memTotal - memAvail);

	var rows = [
		[_('Custom Note'), data.custom_note || '-'],
		[_('Service Enabled'), Number(data.enabled) === 1 ? _('Enabled') : _('Disabled')],
		[_('Proxy Core Status'), renderProxyStatus(data)],
		[_('Active Node'), formatActiveNode(data)],
		[_('Proxy Mode'), formatProxyMode(data)],
		[_('Subscription'), formatSubStatus(data)],
		[_('System Uptime'), formatUptime(data.uptime)],
		[_('Load Average'), data.load_avg || '-'],
		[_('Memory (Used / Total)'), formatMiB(memUsed) + ' / ' + formatMiB(memTotal) + ' (' + _('Avail') + ': ' + formatMiB(memAvail) + ')'],
		[_('Overlay Flash (Used / Avail / Total)'), formatMiB(data.overlay_used_kb) + ' / ' + formatMiB(data.overlay_avail_kb) + ' / ' + formatMiB(data.overlay_total_kb)]
	];

	return E('table', { 'class': 'table' },
		E('tbody', {}, rows.map(function(row) {
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '35%' }, E('strong', {}, row[0])),
				E('td', { 'class': 'td left' }, row[1])
			]);
		}))
	);
}

return view.extend({
	pollFn: null,
	statusBox: null,
	noticeBox: null,

	load: function() {
		return callStatus().catch(function() {
			return null;
		});
	},

	refreshStatus: function() {
		var self = this;
		return callStatus().then(function(data) {
			if (!self.statusBox || !self.statusBox.isConnected)
				return;
			if (self.noticeBox)
				self.noticeBox.style.display = 'none';
			dom.content(self.statusBox, renderStatusTable(data || {}));
		}).catch(function() {
			if (self.noticeBox && self.noticeBox.isConnected)
				self.noticeBox.style.display = '';
		});
	},

	handleAction: function(actionName, ev) {
		var self = this;
		var btn = (ev && ev.currentTarget && ev.currentTarget.tagName === 'BUTTON')
			? ev.currentTarget
			: null;

		if (btn)
			btn.disabled = true;

		return callRunAction(actionName).then(function(res) {
			var ok = res && res.code === 0;
			var msg = (res && res.message) ? _(res.message) : (ok ? _('Done') : _('Action failed'));
			ui.addNotification(null, E('p', {}, msg), ok ? 'info' : 'warning');
			if (ok)
				return self.refreshStatus();
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		}).then(function() {
			if (btn)
				btn.disabled = false;
		});
	},

	render: function(initialData) {
		var self = this;
		var hasInitial = initialData !== null && typeof initialData === 'object';
		var interval = clampInterval(hasInitial ? initialData.refresh_interval : 5);

		this.noticeBox = E('div', {
			'class': 'alert-message warning',
			'style': hasInitial ? 'display:none;margin-bottom:8px;' : 'margin-bottom:8px;'
		}, _('Status refresh failed'));

		this.statusBox = E('div', { 'id': 'k2p-panel-status' },
			renderStatusTable(hasInitial ? initialData : {}));

		if (this.pollFn)
			poll.remove(this.pollFn);

		this.pollFn = function() {
			return self.refreshStatus();
		};
		poll.add(this.pollFn, interval);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('K2P Control Panel')),
			E('div', { 'class': 'cbi-map-descr' },
				_('Custom LuCI Web panel template for Phicomm K2P A1 (ImmortalWrt 24.10).')),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Runtime Overview')),
				this.noticeBox,
				this.statusBox
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Quick Actions')),
				E('div', { 'style': 'display:flex;gap:10px;flex-wrap:wrap;padding:8px 0;' }, [
					E('button', {
						'class': 'btn cbi-button cbi-button-apply',
						'click': ui.createHandlerFn(this, 'handleAction', 'reload_panel')
					}, _('Reload Panel Service')),
					E('button', {
						'class': 'btn cbi-button cbi-button-apply',
						'click': ui.createHandlerFn(this, 'handleAction', 'reload_proxy')
					}, _('Reload Proxy')),
					E('button', {
						'class': 'btn cbi-button cbi-button-action',
						'click': ui.createHandlerFn(this, 'handleAction', 'drop_caches')
					}, _('Drop Page Caches'))
				])
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
