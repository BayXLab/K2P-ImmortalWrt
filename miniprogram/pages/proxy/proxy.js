const api = require('../../utils/api');

function modeDescription(mode) {
  if (mode === 'chnroute') return '大陆 IPv4 直连，其余流量自动走转发并启用域名嗅探（推荐）';
  if (mode === 'gfw' || mode === 'domain_list') return '仅预设域名列表走转发，其余直连';
  if (mode === 'global') return '除局域网与线路服务器外，全部流量走转发';
  return '';
}

Page({
  data: {
    enabled: false,
    autoFailover: true,
    proxyMode: 'chnroute',
    modeDesc: modeDescription('chnroute'),
    failoverInterval: '2m',
    failoverMaxText: '6',
    activeNode: '',
    nodes: [],
    filteredNodes: [],
    keyword: '',
    busy: false
  },

  onShow() {
    const conn = getApp().getConnection();
    if (!conn || !conn.token) {
      wx.reLaunch({ url: '/pages/login/login' });
      return;
    }
    this.loadNodes();
  },

  onPullDownRefresh() {
    this.loadNodes().then(() => wx.stopPullDownRefresh());
  },

  loadNodes() {
    return api.listNodes().then((res) => {
      const nodes = Array.isArray(res.nodes) ? res.nodes : [];
      const mode = res.proxy_mode || 'chnroute';
      const maxN = Number(res.failover_max_nodes) || 0;
      this.setData({
        enabled: Number(res.proxy_enabled) === 1,
        autoFailover: Number(res.auto_failover) === 1,
        proxyMode: mode === 'domain_list' ? 'gfw' : mode,
        modeDesc: modeDescription(mode),
        failoverInterval: res.failover_interval || '2m',
        failoverMaxText: maxN === 0 ? '全部' : String(maxN),
        activeNode: res.active_node || '',
        nodes
      });
      this.applyFilter(this.data.keyword);
    }).catch((err) => {
      wx.showToast({ title: err.message || '加载失败', icon: 'none' });
    });
  },

  applyFilter(keyword) {
    const kw = String(keyword || '').trim().toLowerCase();
    const list = kw
      ? this.data.nodes.filter((n) =>
          String(n.remarks || '').toLowerCase().indexOf(kw) >= 0 ||
          String(n.protocol || '').toLowerCase().indexOf(kw) >= 0)
      : this.data.nodes;
    this.setData({ filteredNodes: list });
  },

  onSearch(ev) {
    const keyword = ev.detail.value || '';
    this.setData({ keyword });
    this.applyFilter(keyword);
  },

  applyChange(params, successText) {
    if (this.data.busy) return Promise.resolve();
    this.setData({ busy: true });
    wx.showLoading({ title: '应用中...', mask: true });
    return api.setProxy(params).then((res) => {
      wx.hideLoading();
      if (res.code === 0) {
        wx.showToast({ title: successText || '已生效', icon: 'success' });
      } else {
        wx.showModal({ title: '操作失败', content: res.message || '设置未生效', showCancel: false });
      }
      return this.loadNodes();
    }).catch((err) => {
      wx.hideLoading();
      wx.showModal({ title: '请求失败', content: err.message || '网络异常', showCancel: false });
      return this.loadNodes();
    }).then(() => {
      this.setData({ busy: false });
    });
  },

  onToggleEnabled(ev) {
    this.applyChange({ enabled: ev.detail.value ? '1' : '0' }, ev.detail.value ? '已启用' : '已关闭');
  },

  onToggleFailover(ev) {
    this.applyChange({ auto_failover: ev.detail.value ? '1' : '0' }, ev.detail.value ? '已开启择优' : '已切单线路');
  },

  onModeChange(ev) {
    const mode = ev.currentTarget.dataset.mode;
    if (!mode || mode === this.data.proxyMode) return;
    this.applyChange({ proxy_mode: mode }, '模式已切换');
  },

  onClearPrefer() {
    this.applyChange({ node: '', auto_failover: '1' }, '已切为自动选择');
  },

  onSelectNode(ev) {
    const id = ev.currentTarget.dataset.id;
    const remarks = ev.currentTarget.dataset.remarks || id;
    if (!id || id === this.data.activeNode) return;
    wx.showModal({
      title: '切换优先线路',
      content: '切换到「' + remarks + '」并重载服务？',
      success: (res) => {
        if (res.confirm) {
          this.applyChange({ node: id }, '线路已切换');
        }
      }
    });
  }
});
