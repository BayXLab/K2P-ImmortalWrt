const api = require('../../utils/api');

Page({
  data: {
    busy: false,
    loadingLogs: false,
    logs: [],
    connText: '',
    connModeText: ''
  },

  onShow() {
    const conn = getApp().getConnection();
    if (!conn || !conn.token) {
      wx.reLaunch({ url: '/pages/login/login' });
      return;
    }
    this.setData({
      connText: conn.baseUrl + ' (' + (conn.username || 'root') + ')',
      connModeText: conn.mode === 'remote' ? '公网 HTTPS' : '局域网'
    });
    this.onRefreshLogs();
  },

  onRunAction(ev) {
    const action = ev.currentTarget.dataset.action;
    const label = ev.currentTarget.dataset.label || '执行操作';
    if (!action || this.data.busy) return;
    this.setData({ busy: true });
    wx.showLoading({ title: label + '...', mask: true });
    api.runAction(action).then((res) => {
      wx.hideLoading();
      if (res.code === 0) {
        wx.showToast({ title: '已完成', icon: 'success' });
      } else {
        wx.showModal({ title: '操作失败', content: res.message || '执行失败', showCancel: false });
      }
      this.onRefreshLogs();
    }).catch((err) => {
      wx.hideLoading();
      wx.showModal({ title: '请求失败', content: err.message || '网络异常', showCancel: false });
    }).then(() => {
      this.setData({ busy: false });
    });
  },

  onUpdateSub() {
    if (this.data.busy) return;
    this.setData({ busy: true });
    wx.showLoading({ title: '更新规则中...', mask: true });
    api.updateSub().then((res) => {
      wx.hideLoading();
      if (res.code === 0) {
        wx.showToast({ title: `已更新 ${res.imported || 0} 条`, icon: 'success' });
      } else {
        wx.showModal({ title: '更新提示', content: res.message || '更新失败', showCancel: false });
      }
      this.onRefreshLogs();
    }).catch((err) => {
      wx.hideLoading();
      wx.showModal({ title: '更新失败', content: err.message || '网络异常', showCancel: false });
    }).then(() => {
      this.setData({ busy: false });
    });
  },

  onRefreshLogs() {
    if (this.data.loadingLogs) return;
    this.setData({ loadingLogs: true });
    api.getLogs(35).then((res) => {
      this.setData({ logs: Array.isArray(res.lines) ? res.lines : [] });
    }).catch((err) => {
      wx.showToast({ title: err.message || '日志读取失败', icon: 'none' });
    }).then(() => {
      this.setData({ loadingLogs: false });
    });
  },

  onLogout() {
    wx.showModal({
      title: '退出登录',
      content: '确认销毁当前路由器会话并回到登录页？',
      success: (res) => {
        if (res.confirm) {
          api.logout();
        }
      }
    });
  }
});
