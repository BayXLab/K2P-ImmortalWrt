'use strict';
'require view';
'require rpc';
'require poll';
'require ui';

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

function formatMB(kb) {
	if (!kb || kb <= 0) return '0.0 MB';
	return (kb / 1024).toFixed(1) + ' MB';
}

function formatUptime(sec) {
	sec = Number(sec) || 0;
	var d = Math.floor(sec / 86400);
	var h = Math.floor((sec % 86400) / 3600);
	var m = Math.floor((sec % 3600) / 60);
	return (d > 0 ? d + 'd ' : '') + h + 'h ' + m + 'm';
}

function renderStatusTable(data) {
	var memTotal = data.mem_total_kb || 0;
	var memAvail = data.mem_avail_kb || 0;
	var memUsed = Math.max(0, memTotal - memAvail);

	var rows = [
		[_('Custom Note'), data.custom_note || '-'],
		[_('Service Enabled'), data.enabled ? _('Enabled') : _('Disabled')],
		[_('Proxy Core Status'), data.proxy_running
			? E('span', { 'style': 'color:#2e7d32;font-weight:bold' }, _('Running'))
			: E('span', { 'style': 'color:#c62828;font-weight:bold' }, _('Stopped'))],
		[_('System Uptime'), formatUptime(data.uptime)],
		[_('Load Average'), data.load_avg || '-'],
		[_('Memory (Used / Total)'), formatMB(memUsed) + ' / ' + formatMB(memTotal) + ' (' + _('Avail') + ': ' + formatMB(memAvail) + ')'],
		[_('Overlay Flash (Avail / Total)'), formatMB(data.overlay_avail_kb) + ' / ' + formatMB(data.overlay_total_kb)]
	];

	return E('table', { 'class': 'table' },
		rows.map(function(row) {
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '35%' }, E('strong', {}, row[0])),
				E('td', { 'class': 'td left' }, row[1])
			]);
		})
	);
}

return view.extend({
	load: function() {
		return callStatus();
	},

	handleAction: function(actionName) {
		return callRunAction(actionName).then(function(res) {
			ui.addNotification(null, E('p', {}, res.message || _('Done')), res.code === 0 ? 'info' : 'warning');
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	render: function(initialData) {
		var statusBox = E('div', { 'id': 'k2p-panel-status' }, renderStatusTable(initialData || {}));

		poll.add(function() {
			return callStatus().then(function(data) {
				var el = document.getElementById('k2p-panel-status');
				if (el) {
					el.innerHTML = '';
					el.appendChild(renderStatusTable(data || {}));
				}
			});
		}, 5);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('K2P Control Panel')),
			E('div', { 'class': 'cbi-map-descr' },
				_('Custom LuCI Web panel template for Phicomm K2P A1 (ImmortalWrt 24.10).')),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Runtime Overview')),
				statusBox
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Quick Actions')),
				E('div', { 'style': 'display:flex;gap:10px;flex-wrap:wrap;padding:8px 0;' }, [
					E('button', {
						'class': 'btn cbi-button cbi-button-apply',
						'click': ui.createHandlerFn(this, 'handleAction', 'reload_panel')
					}, _('Reload Panel Service')),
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
