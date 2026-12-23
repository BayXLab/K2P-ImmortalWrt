const STORAGE_KEY = 'k2p_connection';

App({
  globalData: {
    connection: null
  },

  onLaunch() {
    try {
      const saved = wx.getStorageSync(STORAGE_KEY);
      if (saved && saved.baseUrl) {
        this.globalData.connection = saved;
      }
    } catch (e) {
      this.globalData.connection = null;
    }
  },

  saveConnection(conn) {
    // Never persist plaintext router passwords to disk
    const sanitized = {
      mode: conn.mode === 'remote' ? 'remote' : 'lan',
      baseUrl: conn.baseUrl || '',
      hostInput: conn.hostInput || '',
      username: conn.username || 'root',
      gatewayKey: conn.gatewayKey || '',
      token: conn.token || ''
    };
    this.globalData.connection = sanitized;
    wx.setStorageSync(STORAGE_KEY, sanitized);
  },

  clearSession() {
    const cur = this.globalData.connection || wx.getStorageSync(STORAGE_KEY) || {};
    const kept = {
      mode: cur.mode === 'remote' ? 'remote' : 'lan',
      baseUrl: cur.baseUrl || '',
      hostInput: cur.hostInput || '',
      username: cur.username || 'root',
      gatewayKey: cur.gatewayKey || '',
      token: ''
    };
    this.globalData.connection = kept;
    wx.setStorageSync(STORAGE_KEY, kept);
  },

  getConnection() {
    if (this.globalData.connection) {
      return this.globalData.connection;
    }
    try {
      const saved = wx.getStorageSync(STORAGE_KEY);
      if (saved && saved.baseUrl) {
        this.globalData.connection = saved;
        return saved;
      }
    } catch (e) {
      return null;
    }
    return null;
  }
});
