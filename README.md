# 斐讯 K2P A1 定制软路由（ImmortalWrt 24.10.7 ImageBuilder + 原生 ucode 代理 + 微信小程序）

专为 **斐讯 K2P A1 原版硬件（MT7621A / MT7615DN / 16MB 闪存 / 128MB 内存 / Breed 引导）** 打造的极轻量 ImmortalWrt **24.10.7** 软路由与 **LuCI + 微信小程序** 全栈二次开发工程。

## 核心特性

- **极速云编译（~1 分钟）**：常规固件直接使用官方 **ImmortalWrt `24.10.7` ImageBuilder** + SHA256 校验（**`256 KiB` SquashFS XZ、无 UPX、全量 `mbedTLS`**），实测成品 **`14.19 MiB`（`14,877,762` B，167 个包，`/overlay` 剩余 `1,152 KiB`）**。
- **零 PassWall / 零 Lua 5.1 原生透明代理**：由 `luci-app-k2p-panel` 内置的原生 **`ucode` `k2p_proxy`** 驱动精简版 **`sing-box` 1.14.x** + `dnsmasq-full` + `fw4 / nftables`：
  - **`chnroute` 绕过大陆（默认）**：内置 `cn_v4.txt.gz`（7,456 条合并中国 IPv4 CIDR，gzip 仅 `25 KB`），国内直连、海外全量代理并启用 `sing-box` **`action: "sniff"`**；保留 `gfw`（域名分流）与 `global`（全局）模式可随时切换。
  - **冷启动 NTP 直连**：`chnroute` / `global` 模式放行常见 NTP 域名直连解析，避免无 RTC 电池断电重启后的时钟与 TLS 死锁。
  - **`urltest` 自动容灾择优**：默认每 `2m` 探测池内 `6` 条候选节点（可调），故障自动切换至延迟最低的可用线路。
  - **订阅定时自动更新**：`update_sub.uc` + BusyBox `crond`（0 额外包），携带 `clash-verge` UA、SSRF 拦截、原子目录锁与 `256 KiB` 上限保护，仅成功后重载，先 `commit` 再重解析真实 UCI ID 保持优先节点。
- **双端管理界面**：
  - **LuCI Web 后台**：`packages/luci-app-k2p-panel/`（`v2.3.1`，原生 `ucode` RPCD 后端 + 内置简体中文 `.lmo`）。
  - **原生微信小程序**：[miniprogram/](miniprogram/)（零 npm 依赖，支持局域网直连 + 公网备案 HTTPS 网关，搭配 [deploy/](deploy/) 模板与备案指南）。

---

## 目录结构

```text
.
├── .github/workflows/
│   ├── build-k2p.yml                      # 常规构建：~1m ImageBuilder（SHA256 校验、资产/清单断言）
│   └── build-singbox-sdk.yml              # 按需手动触发：SDK 编译精简版 sing-box 1.14.x IPK
├── configs/
│   └── k2p_packages.txt                   # ImageBuilder 精简包清单（167 包，无 PassWall/Lua/OpenSSL/IPv6）
├── deploy/
│   ├── nginx-k2p-gateway.conf             # 公网 HTTPS Nginx 反向代理模板（仅放行 POST /ubus + 限流）
│   └── README.md                          # 微信开发者工具调试、双备案与受限 rpcd 账号指南
├── files/etc/uci-defaults/99-k2p-custom   # 首次开机初始化（192.168.6.1、Wi-Fi 默认关闭、关闭流卸载）
├── miniprogram/                           # 原生微信小程序（总览 / 路由 / 操作 / 登录）
├── packages/luci-app-k2p-panel/           # 自定义 LuCI 面板 + 原生 ucode 代理（v2.3.1）
│   ├── Makefile
│   ├── htdocs/.../view/k2p_panel/         # overview.js、proxy.js、settings.js
│   ├── po/zh_Hans/k2p_panel.po            # 中文翻译（CI 内置 po2lmo 编译为 .lmo）
│   └── root/
│       ├── etc/config/{k2p_panel,k2p_proxy}
│       ├── etc/init.d/{k2p_panel,k2p_proxy}
│       ├── etc/k2p_proxy/cn_v4.txt.gz     # 17mon/china_ip_list 合并压缩库（7,456 CIDRs）
│       └── usr/share/
│           ├── k2p_proxy/{gen_config,import_clash,update_sub}.uc
│           ├── luci/menu.d/
│           └── rpcd/{acl.d/,ucode/k2p_panel.uc}
└── scripts/
    ├── check-size.sh                      # 0xf60000 (16,121,856 B) 64 KiB 块对齐体积校验
    ├── singbox-trim.sh                    # sing-box 协议与子命令精简（供 SDK 工作流使用）
    └── dev-local.sh                       # 本地热更新 push-luci & ImageBuilder 合成辅助
```

---

## 一、云端构建

1. **首次编译 `sing-box` IPK**（仅升级 `sing-box` 时重跑）：在 **Actions** 手动运行 `Build Trimmed sing-box IPK (SDK)`，自动发布 `sing-box-sdk-*` Release。
2. **常规出固件（~1 分钟）**：改动命中 `configs/k2p_packages.txt`、`files/**`、`packages/**`、`scripts/check-size.sh` 或工作流时自动触发 `build-k2p.yml`（仅改 `miniprogram/` 或 `deploy/` 不会触发固件编译）。推送 `v*`/`k2p-*` tag 或手动勾选 `release_tag=true` 可发布到 Releases。

## 二、Breed 刷机与初始登录

1. 电脑网线直连 **LAN 口**，按住复位键通电进入 Breed（`http://192.168.1.1`）。
2. 选择 **固件更新** -> 上传 `*phicomm_k2p-squashfs-sysupgrade.bin` -> **闪存布局务必选 `斐讯（0xA0000）`**（分区 `0xf60000` = `16,121,856` B）。
3. 重启 1–2 分钟后访问 `http://192.168.6.1`（或 `https://192.168.6.1`），`root` 首次**无密码**，全部无线默认**关闭（`disabled='1'`）**，请先设密码与 Wi-Fi 加密后再开启。

## 三、二次开发与小程序联调

```bash
chmod +x scripts/dev-local.sh
./scripts/dev-local.sh push-luci 192.168.6.1   # 2 秒热更新（不覆盖 /etc/config/*，不编 .lmo）
./scripts/dev-local.sh build-ib <ib_dir>       # 本地 ImageBuilder 合成并校验 16MB 闪存
```

微信小程序打开方式与公网备案步骤见 [deploy/README.md](deploy/README.md)。

## 四、16MB 闪存与包清单说明

- `firmware` 分区（`0xA0000`）：`16,121,856` B（246 × 64 KiB 块）；`check-size.sh` 告警阈值 `14.50 MiB`，硬上限 `14.875 MiB`（保底 `512 KiB` `/overlay`）。
- ImmortalWrt `24.10.7` `ramips/mt7621` 中 `ubi-utils` 被 `base-files`/`fstools` 硬依赖、`shellsync` 被 `ppp` 硬依赖，无法排除；OpenSSL、PassWall、Lua 5.1、`chinadns-ng`、`curl`、`coreutils`、`ip-full`、`luci-proto-ipv6`、`luci-app-package-manager` 均已彻底剔除。
- `99-k2p-custom` 默认关闭软/硬件流卸载（`flow_offloading='0'`、`flow_offloading_hw='0'`），确保不绕过 `nftables` TPROXY。
