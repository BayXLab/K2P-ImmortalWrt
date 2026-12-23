const api = require('../../utils/api');

Page({
  data: {
    mode: 'lan',
    hostInput: 'http://192.168.6.1',
    gatewayKey: '',
    username: 'root',
    password: '',
    loading: false
  },

  onLoad() {
    const conn = getApp().getConnection();
    if (conn) {
      this.setData({
        mode: conn.mode || 'lan',
        hostInput: conn.hostInput || (conn.mode === 'remote' ? '' : 'http://192.168.6.1'),
        gatewayKey: conn.gatewayKey || '',
        username: conn.username || 'root'
      });
    }
  },

  onModeTap(ev) {
    const mode = ev.currentTarget.dataset.mode;
    const hostInput = mode === 'lan'
      ? (this.data.hostInput.indexOf('https://') === 0 ? 'http://192.168.6.1' : (this.data.hostInput || 'http://192.168.6.1'))
      : (this.data.hostInput === 'http://192.168.6.1' ? '' : this.data.hostInput);
    this.setData({ mode, hostInput });
  },

  onHostInput(ev) {
    this.setData({ hostInput: ev.detail.value });
  },

  onGatewayKeyInput(ev) {
    this.setData({ gatewayKey: ev.detail.value });
  },

  onUsernameInput(ev) {
    this.setData({ username: ev.detail.value });
  },

  onPasswordInput(ev) {
    this.setData({ password: ev.detail.value });
  },

  onSubmit() {
    if (this.data.loading) return;
    this.setData({ loading: true });

    api.login({
      mode: this.data.mode,
      hostInput: this.data.hostInput,
      username: this.data.username,
      password: this.data.password,
      gatewayKey: this.data.gatewayKey
    }).then(() => {
      this.setData({ password: '' });
      wx.switchTab({ url: '/pages/overview/overview' });
    }).catch((err) => {
      wx.showModal({
        title: '连接失败',
        content: err.message || '请检查地址、密钥或密码',
        showCancel: false
      });
    }).then(() => {
      this.setData({ loading: false });
    });
  }
});
