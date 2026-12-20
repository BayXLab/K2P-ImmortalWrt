'use strict';
'require view';
'require form';

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('k2p_panel', _('K2P Panel Settings'),
			_('Configure custom options stored in /etc/config/k2p_panel. Saving & Applying automatically triggers /etc/init.d/k2p_panel reload.'));

		s = m.section(form.NamedSection, 'global', 'main', _('General Settings'));
		s.anonymous = false;
		s.addremove = false;

		o = s.option(form.Flag, 'enabled', _('Enable Service'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'custom_note', _('Custom Note'),
			_('Displayed on the Overview dashboard.'));
		o.default = 'K2P A1 Custom Firmware';
		o.maxlength = 128;
		o.rmempty = true;

		o = s.option(form.Value, 'refresh_interval', _('Status Refresh Interval (s)'),
			_('Applies when reloading the Overview page.'));
		o.datatype = 'and(uinteger,range(2,60))';
		o.default = '5';
		o.rmempty = false;

		o = s.option(form.ListValue, 'log_level', _('Log Level'));
		o.value('debug', _('Debug'));
		o.value('info', _('Info'));
		o.value('warn', _('Warning'));
		o.value('error', _('Error'));
		o.default = 'info';

		return m.render();
	}
});
