# K2P 路由管家微信小程序 · 部署与备案指南

本目录配合 [miniprogram/](../miniprogram/) 与路由器端 `luci-app-k2p-panel v2.3.1+` 原生 `/ubus` 接口使用，**无需在 K2P 上安装任何额外软件**。

## 1. 局域网快速调试（5 分钟跑通）
1. 下载安装 **微信开发者工具**，导入目录：`miniprogram/`。
2. 将 [project.config.json](../miniprogram/project.config.json) 中的 `YOUR_MINIPROGRAM_APPID` 换成你自己的小程序 AppID（仅本地体验可用测试号）。
3. 开发者工具右上角 **详情 → 本地设置**，勾选「不校验合法域名、web-view、TLS 版本以及 HTTPS 证书」。
4. 手机/电脑连接 K2P Wi-Fi，登录页选择 **局域网直连**，输入 `http://192.168.6.1` 与路由器密码即可使用。

> 提示：真机调试 / 体验版访问局域网 HTTP 需要在右上角 `...` 菜单打开「开发调试」。

## 2. 公网远程 + 备案流程（正式上线必做）
公网访问微信正式版小程序**必须同时完成两类备案**：
1. **域名 ICP 备案**：准备国内云厂商服务器（VPS）与域名，完成 ICP 备案并申请有效 HTTPS 证书（如 Let's Encrypt）。
2. **小程序备案**：在微信公众平台（`mp.weixin.qq.com`）提交小程序备案（个人主体也可备案）。
   - **类目建议**：`工具 → 设备管理` 或 `效率`。
   - **审核注意事项**：界面文案已保持中性（`智能分流 / 域名分流 / 全局转发 / 线路切换 / 规则更新`），请勿在小程序名称、简介或截图中使用「VPN / 翻墙 / 科学上网 / 绕过防火墙」等敏感词，以免被驳回。
3. **配置合法域名**：在微信公众平台 **开发管理 → 开发设置 → 服务器域名** 中，将 `https://k2p.yourdomain.com` 加入 `request` 合法域名。

## 3. 公网反向代理架构（强烈推荐）
不要往 K2P 的 `16 MB` 闪存里硬塞 `frpc` 或直接把路由器 `80` 端口映射到公网。推荐拓扑：

```text
微信小程序 (4G/5G)
  -> https://k2p.yourdomain.com/ubus  (备案 VPS + Nginx TLS + X-K2P-Key + 2r/s 限流)
  -> WireGuard / frp 私有隧道          (建议跑在家里其他常开设备，如 NAS / 小主机 / 树莓派)
  -> http://192.168.6.1/ubus          (K2P A1 原生 uhttpd-mod-ubus)
```

使用模板 [nginx-k2p-gateway.conf](./nginx-k2p-gateway.conf)（Nginx >= 1.25.1；旧版将 `listen 443 ssl; http2 on;` 改回 `listen 443 ssl http2;`）：
- 仅放行 `POST /ubus`，屏蔽 `/cgi-bin/luci` 与其他一切路径；
- 请求体限制 `16k` + `2r/s`（突发 6）限流 + 超限返回 `429`；
- 强校验请求头 `X-K2P-Key`（**务必将 `CHANGE_ME_LONG_RANDOM_KEY` 替换为 32 位以上随机密钥**；注意客户端密钥只用于过滤扫描器，不能替代下方的受限账号认证）。

## 4. 受限 `rpcd` 账号配置（公网强烈推荐）
切勿在公网长期使用 `root` 登录！在 K2P SSH 中创建仅拥有 `luci-app-k2p-panel` ACL 的受限账号（先用 `uhttpd -m '强密码'` 生成 `$p$` 哈希）：

```text
# /etc/config/rpcd 追加（然后 /etc/init.d/rpcd restart）
config login
	option username 'k2papp'
	option password '$p$YOUR_UHTTPD_MD5_OR_SHA256_HASH'
	list read 'luci-app-k2p-panel'
	list write 'luci-app-k2p-panel'
```

这样即使 `/ubus` 网关遭到凭据泄露，攻击者也**无法**调用 `file.*`、`system.*`、`uci.*` 其他配置或获取 `root` Shell。

## 5. 安全检查清单
- [ ] 已将 `nginx-k2p-gateway.conf` 中 `CHANGE_ME_LONG_RANDOM_KEY` 替换为强随机值并启用 HTTPS。
- [ ] 已创建受限 `rpcd` 账号 `k2papp` 且小程序登录页未再使用 `root`。
- [ ] `status` / `list_nodes` 接口**永不回传** `password`、`uuid`、`server`、`port`、`sni`、`sub_url`；`get_logs` 自动脱敏 URL、token、`Authorization`/`Cookie`/`Bearer`。
- [ ] 微信小程序客户端**不落盘保存明文密码**，仅保存 `ubus_rpc_session` 会话令牌（退出或过期即销毁）。
- [ ] 定期在路由器本地 Web 后台维护 `sub_url` 与节点信息，不要将包含 token 的订阅链接或网关密钥提交到 Git 仓库。
