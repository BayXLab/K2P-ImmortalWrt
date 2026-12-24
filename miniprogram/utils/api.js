const UBUS_ANON = '00000000000000000000000000000000';
let rpcId = 1;
let redirecting = false;

function normalizeBaseUrl(mode, rawInput) {
  let s = String(rawInput || '').trim().replace(/\/+$/, '');
  if (!s) {
    s = mode === 'remote' ? '' : 'http://192.168.6.1';
  }
  if (!s) {
    throw new Error('请输入公网 HTTPS 地址');
  }
  if (mode === 'remote') {
    if (!/^https:\/\//i.test(s)) {
      if (/^http:\/\//i.test(s)) {
        throw new Error('公网远程模式必须使用 HTTPS');
      }
      s = 'https://' + s;
    }
  } else if (!/^https?:\/\//i.test(s)) {
    s = 'http://' + s;
  }
  return s.replace(/\/ubus$/i, '');
}

function redirectToLogin() {
  if (redirecting) {
    return;
  }
  const pages = getCurrentPages();
  const top = pages[pages.length - 1];
  if (top && top.route === 'pages/login/login') {
    return;
  }
  redirecting = true;
  wx.reLaunch({
    url: '/pages/login/login',
    complete() {
      redirecting = false;
    }
  });
}

function buildHeaders(conn) {
  const header = { 'Content-Type': 'application/json' };
  if (conn.mode === 'remote' && conn.gatewayKey) {
    header['X-K2P-Key'] = conn.gatewayKey;
  }
  return header;
}

function ubusCall(object, method, args, options) {
  const app = getApp();
  const conn = (options && options.conn) || app.getConnection();
  const allowAnon = Boolean(options && options.allowAnon);
  const timeout = (options && options.timeout) || 12000;

  if (!conn || !conn.baseUrl) {
    if (!allowAnon) {
      redirectToLogin();
    }
    return Promise.reject(new Error('未连接路由器'));
  }

  const session = allowAnon ? UBUS_ANON : (conn.token || '');
  if (!session) {
    redirectToLogin();
    return Promise.reject(new Error('登录已过期，请重新登录'));
  }

  const body = {
    jsonrpc: '2.0',
    id: rpcId++,
    method: 'call',
    params: [session, object, method, args || {}]
  };

  return new Promise((resolve, reject) => {
    wx.request({
      url: conn.baseUrl + '/ubus',
      method: 'POST',
      data: body,
      header: buildHeaders(conn),
      timeout,
      success(res) {
        if (res.statusCode === 401 || res.statusCode === 403) {
          if (!allowAnon) {
            app.clearSession();
            redirectToLogin();
          }
          reject(new Error(res.statusCode === 403 ? '网关拒绝访问或密钥无效 (403)' : '认证失败 (401)'));
          return;
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          reject(new Error('HTTP 错误: ' + res.statusCode));
          return;
        }
        const payload = res.data;
        if (!payload || payload.error || !Array.isArray(payload.result)) {
          const msg = (payload && payload.error && payload.error.message) || '路由器返回格式异常';
          reject(new Error(msg));
          return;
        }
        const code = payload.result[0];
        const data = payload.result[1];
        if (code === 6) {
          if (!allowAnon) {
            app.clearSession();
            redirectToLogin();
          }
          reject(new Error(allowAnon ? '用户名或密码错误' : '会话已过期，请重新登录'));
          return;
        }
        if (code !== 0) {
          reject(new Error('接口错误码: ' + code));
          return;
        }
        resolve(data || {});
      },
      fail(err) {
        const msg = (err && err.errMsg) || '网络请求失败';
        if (msg.indexOf('domain list') >= 0) {
          reject(new Error('域名未加入微信合法域名（局域网请在调试模式或开发者工具关闭域名校验）'));
          return;
        }
        if (msg.indexOf('timeout') >= 0) {
          reject(new Error('连接超时，请检查网络或路由器地址'));
          return;
        }
        reject(new Error(msg));
      }
    });
  });
}

function login({ mode, hostInput, username, password, gatewayKey }) {
  const baseUrl = normalizeBaseUrl(mode, hostInput);
  const conn = {
    mode: mode === 'remote' ? 'remote' : 'lan',
    baseUrl,
    hostInput: String(hostInput || '').trim() || baseUrl,
    username: String(username || 'root').trim() || 'root',
    gatewayKey: String(gatewayKey || '').trim(),
    token: ''
  };
  return ubusCall('session', 'login', {
    username: conn.username,
    password: String(password || '')
  }, { conn, allowAnon: true, timeout: 10000 }).then((data) => {
    if (!data || !data.ubus_rpc_session) {
      throw new Error('登录失败，未返回会话令牌');
    }
    conn.token = data.ubus_rpc_session;
    getApp().saveConnection(conn);
    return conn;
  });
}

function logout() {
  const app = getApp();
  const conn = app.getConnection();
  const finish = () => {
    app.clearSession();
    redirectToLogin();
  };
  if (conn && conn.token && conn.baseUrl) {
    return ubusCall('session', 'destroy', {}, { conn }).catch(() => {}).then(finish);
  }
  finish();
  return Promise.resolve();
}

function getStatus() {
  return ubusCall('luci.k2p_panel', 'status', {});
}

function listNodes() {
  return ubusCall('luci.k2p_panel', 'list_nodes', {});
}

function setProxy(params) {
  return ubusCall('luci.k2p_panel', 'set_proxy', params, { timeout: 20000 });
}

function runAction(action) {
  return ubusCall('luci.k2p_panel', 'run_action', { action }, { timeout: 20000 });
}

function updateSub() {
  return ubusCall('luci.k2p_panel', 'update_sub', { url: '' }, { timeout: 30000 });
}

function getLogs(limit) {
  return ubusCall('luci.k2p_panel', 'get_logs', { limit: limit || 30 });
}

function formatModeLabel(mode) {
  if (mode === 'chnroute') return '智能分流';
  if (mode === 'gfw' || mode === 'domain_list') return '域名分流';
  if (mode === 'global') return '全局转发';
  return mode || '-';
}

module.exports = {
  normalizeBaseUrl,
  login,
  logout,
  getStatus,
  listNodes,
  setProxy,
  runAction,
  updateSub,
  getLogs,
  formatModeLabel
};
