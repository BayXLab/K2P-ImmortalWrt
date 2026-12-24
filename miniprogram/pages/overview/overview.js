const api = require('../../utils/api');

function fmtMiB(kb) {
  const n = Number(kb) || 0;
  return (n / 1024).toFixed(1) + ' MiB';
}

function fmtUptime(sec) {
  const s = Math.max(0, Number(sec) || 0);
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  const m = Math.floor((s % 3600) / 60);
  return (d > 0 ? d + '天 ' : '') + h + '时 ' + m + '分';
}

Page({
  timer: null,
  fetching: false,

  data: {
    connLabel: '',
    status: {},
    modeLabel: '-',
    failoverText: '单线路模式',
    uptimeText: '-',
    memUsedText: '-',
    memAvailText: '-',
    memTotalText: '-',
    memPct: 0,
    ovUsedText: '-',
    ovAvailText: '-',
    ovTotalText: '-',
    ovPct: 0,
    updating: false,
    errorMsg: ''
  },

  onShow() {
    const conn = getApp().getConnection();
    if (!conn || !conn.token) {
      wx.reLaunch({ url: '/pages/login/login' });
      return;
    }
    this.setData({
      connLabel: (conn.mode === 'remote' ? '公网 HTTPS · ' : '局域网 · ') + conn.baseUrl.replace(/^https?:\/\//, '')
    });
    this.fetchStatus();
    this.startTimer();
  },

  onHide() {
    this.stopTimer();
  },

  onUnload() {
    this.stopTimer();
  },

  onPullDownRefresh() {
    this.fetchStatus().then(() => wx.stopPullDownRefresh());
  },

  startTimer() {
    this.stopTimer();
    this.timer = setInterval(() => {
      this.fetchStatus();
    }, 5000);
  },

  stopTimer() {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
  },

  fetchStatus() {
    if (this.fetching) {
      return Promise.resolve();
    }
    this.fetching = true;
    return api.getStatus().then((st) => {
      const memTotal = Number(st.mem_total_kb) || 0;
      const memAvail = Number(st.mem_avail_kb) || 0;
      const memUsed = Math.max(0, memTotal - memAvail);
      const memPct = memTotal > 0 ? Math.min(100, Math.round((memUsed / memTotal) * 100)) : 0;

      const ovTotal = Number(st.overlay_total_kb) || 0;
      const ovUsed = Number(st.overlay_used_kb) || 0;
      const ovAvail = Number(st.overlay_avail_kb) || 0;
      const ovPct = ovTotal > 0 ? Math.min(100, Math.round((ovUsed / ovTotal) * 100)) : 0;

      const totalNodes = Number(st.node_count) || 0;
      const poolNodes = st.failover_pool_count != null ? Number(st.failover_pool_count) : totalNodes;
      const failoverText = Number(st.auto_failover) === 1
        ? `自动择优 ${poolNodes}/${totalNodes}`
        : `单线路 (${totalNodes} 条)`;

      this.setData({
        status: st,
        modeLabel: api.formatModeLabel(st.proxy_mode),
        failoverText,
        uptimeText: fmtUptime(st.uptime),
        memUsedText: fmtMiB(memUsed),
        memAvailText: fmtMiB(memAvail),
        memTotalText: fmtMiB(memTotal),
        memPct,
        ovUsedText: fmtMiB(ovUsed),
        ovAvailText: fmtMiB(ovAvail),
        ovTotalText: fmtMiB(ovTotal),
        ovPct,
        errorMsg: ''
      });
    }).catch((err) => {
      this.setData({ errorMsg: err.message || '状态获取失败' });
    }).then(() => {
      this.fetching = false;
    });
  },

  onUpdateSub() {
    if (this.data.updating) return;
    this.setData({ updating: true });
    api.updateSub().then((res) => {
      if (res.code === 0) {
        wx.showToast({ title: `已更新 ${res.imported || 0} 条`, icon: 'success' });
      } else {
        wx.showModal({ title: '更新提示', content: res.message || '更新失败', showCancel: false });
      }
      return this.fetchStatus();
    }).catch((err) => {
      wx.showModal({ title: '更新失败', content: err.message || '网络异常', showCancel: false });
    }).then(() => {
      this.setData({ updating: false });
    });
  },

  onGoProxy() {
    wx.switchTab({ url: '/pages/proxy/proxy' });
  }
});
