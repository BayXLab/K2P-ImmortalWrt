# 斐讯 K2P A1 定制软路由（ImmortalWrt 24.10.7 ImageBuilder + 原生 ucode 代理）

专为 **斐讯 K2P A1 原版硬件（MT7621A / MT7615DN / 16MB 闪存 / 128MB 内存 / Breed 引导）** 打造的极轻量 ImmortalWrt **24.10.7** 软路由与 **LuCI 二次开发工程**（Option 1 精简架构）。

## 核心特性

- **极速云编译（~60 秒）**：常规固件构建直接使用官方 **ImmortalWrt `24.10.7` ImageBuilder** + SHA256 校验（`256 KiB` SquashFS XZ、无 UPX、全量 `mbedTLS`），不再每次从头编译 GCC/内核/Go 工具链。
- **零 PassWall / 零 Lua 5.1 原生透明代理**：由 `luci-app-k2p-panel` 内置的原生 **`ucode` `k2p_proxy`**（`gen_config.uc` + `import_clash.uc` + `init.d/k2p_proxy`）直接驱动精简版 **`sing-box` 1.14.x** + `dnsmasq-full` (`nftset`) + `fw4 / nftables`，支持 **AnyTLS / Hysteria2 / VLESS / Trojan / VMess / Shadowsocks** 与 Clash YAML / 订阅 URL 导入，彻底剔除 PassWall、Lua 5.1、`chinadns-ng`、`curl`、`coreutils`、`ip-full`、`libbpf1`、`lyaml` 等 36 个冗余包。
- **开箱即用的二次开发模板**：`packages/luci-app-k2p-panel/` 采用 OpenWrt 24.10 客户端 JS 视图 + 原生 **`ucode` RPCD 后端**（`k2p_panel.uc`，零子进程轮询）+ UCI + `procd` 触发器 + 内置简体中文 `.lmo`。
- **双轨构建与热更新调试**：
  - `build-singbox-sdk.yml`：仅在升级/修改 `sing-box` 时手动触发一次，使用 ImmortalWrt 24.10.7 SDK + `scripts/singbox-trim.sh` 编译并发布 `sing-box-trimmed-mipsel_24kc.ipk`。
  - `build-k2p.yml`：自动拉取预编译 `sing-box` IPK，现场用固定提交的 `po2lmo` 打包纯 `all` 架构 `luci-app-k2p-panel` IPK，组装并校验 `0xf60000` 闪存上限、256 KiB 块大小与清单纯净度。
  - `scripts/dev-local.sh push-luci`：**2 秒热更新**前端 JS、`ucode` 后端与 `k2p_proxy` 脚本到在线 K2P 路由器。

---

## 目录结构

```text
.
├── .github/workflows/
│   ├── build-k2p.yml                      # 常规构建：~60s ImageBuilder（SHA256 校验、清单断言、独立 release job）
│   └── build-singbox-sdk.yml              # 按需手动触发：SDK 编译精简版 sing-box 1.14.x IPK 并发布 Release
├── configs/
│   ├── k2p_packages.txt                   # ImageBuilder 精简包清单（无 PassWall/Lua/OpenSSL/IPv6 冗余）
│   └── k2p_a1_lite.config                 # [旧版全源码方案参考]
├── files/etc/uci-defaults/99-k2p-custom   # 首次开机初始化（192.168.6.1、Wi-Fi 默认关闭、关闭流卸载）
├── packages/luci-app-k2p-panel/           # 自定义 LuCI 面板 + 原生 ucode 透明代理（v2.0.0）
│   ├── Makefile                           # OpenWrt 包定义（含 conffiles 与依赖）
│   ├── htdocs/.../view/k2p_panel/         # 前端页面：overview.js、settings.js、proxy.js
│   ├── po/zh_Hans/k2p_panel.po            # 中文翻译（CI 内置 po2lmo 编译为 .lmo）
│   └── root/
│       ├── etc/config/{k2p_panel,k2p_proxy}
│       ├── etc/init.d/{k2p_panel,k2p_proxy}
│       └── usr/share/
│           ├── k2p_proxy/{gen_config,import_clash}.uc
│           ├── luci/menu.d/
│           └── rpcd/{acl.d/,ucode/k2p_panel.uc}
├── scripts/
│   ├── check-size.sh                      # 0xf60000 (16,121,856 B) 64 KiB 擦除块对齐体积校验
│   ├── singbox-trim.sh                    # sing-box 协议与子命令精简（供 build-singbox-sdk.yml 使用）
│   ├── dev-local.sh                       # 本地 WSL2/Linux 热更新 push-luci & ImageBuilder/单编辅助
│   └── diy-part{1,2}.sh                   # [旧版全源码方案脚本]
├── feeds/feeds.conf.append                # [旧版全源码方案 feed]
└── patches/                               # [旧版全源码方案补丁目录]
```

---

## 一、GitHub Actions 云编译出固件

### 1. 首次准备：编译一次精简版 `sing-box` IPK
1. 在 GitHub **Actions** 中手动运行 **Build Trimmed sing-box IPK (SDK)**（`.github/workflows/build-singbox-sdk.yml`）。
2. 完成后会自动发布一个 `sing-box-sdk-*` Release，内含固定文件名的 `sing-box-trimmed-mipsel_24kc.ipk`（后续仅在升级 `sing-box` 或修改 `scripts/singbox-trim.sh` 时才需重跑）。

### 2. 日常出固件：ImageBuilder（约 30–60 秒）
1. 推送到 `main`/`master` 且改动命中 `configs/k2p_packages.txt`、`files/**`、`packages/**`、`scripts/check-size.sh`、`.github/workflows/build-k2p.yml` 时自动触发构建；也可在 **Actions** 手动运行 **Build Phicomm K2P A1 ImmortalWrt (ImageBuilder)**（可选指定 `singbox_release_tag` 或 `singbox_ipk_url`）。
2. 仅在推送 `v*`/`k2p-*` Git 标签或手动勾选 `release_tag=true` 时，由独立 `release` job 发布 GitHub Release。
3. 产物清单：
   - `*phicomm_k2p-squashfs-sysupgrade.bin`（Breed 刷机 / 升级）
   - `*phicomm_k2p-initramfs-kernel.bin`（应急恢复，若生成）
   - `luci-app-k2p-panel*.ipk`、`sing-box-trimmed-mipsel_24kc.ipk`
   - `k2p_packages.txt`、`sha256sums`

---

## 二、Breed 刷机与初始登录

1. 电脑网线直连 K2P 的 **LAN 口**，按住复位键通电约 5 秒，访问 `http://192.168.1.1` 进入 **Breed Web 恢复控制台**。
2. 选择 **固件更新** -> 勾选 **固件** -> 上传 `*phicomm_k2p-squashfs-sysupgrade.bin` -> **闪存布局务必选择 斐讯（0xA0000）**（分区 `0xf60000` = `16,121,856` bytes）-> 更新并重启。
3. 等待 1–2 分钟后**保持网线连接 LAN 口**：
   - **管理后台**：`http://192.168.6.1` 或 `https://192.168.6.1`（自签名证书）
   - **账号**：`root`（首次**无密码**，请立即在「系统 -> 管理权」设置强密码）
   - **无线网络**：首次开机默认**关闭全部无线射频（`disabled='1'`）**，请先设置 `root` 密码与 Wi-Fi 加密后再开启。
   - **面板与代理入口**：顶部菜单 **服务 -> K2P 控制面板**（含「状态总览」「透明代理」「参数设置」）。

---

## 三、LuCI 二次开发与本地热更新

```bash
chmod +x scripts/dev-local.sh
./scripts/dev-local.sh push-luci 192.168.6.1
```

在路由器 SSH 中调试：
```bash
ubus list luci.k2p_panel
ubus call luci.k2p_panel status
ubus call luci.k2p_panel run_action '{"action":"reload_proxy"}'
```

> `push-luci` 会同步前端 JS、`k2p_panel.uc`、`k2p_proxy` 脚本、`menu.d`、`acl.d`、`init.d`，但不覆盖 `/etc/config/*`、不编译 `.lmo` 翻译文件。

---

## 四、16MB 闪存与网络说明

- `firmware` MTD 分区（`0xA0000` 布局）为 `0xf60000`（**16,121,856 B = 15.375 MiB**，246 × 64 KiB 块）。
- `scripts/check-size.sh` 按 64 KiB 块对齐校验：警告阈值 **14.50 MiB**，硬上限 **14.875 MiB**（至少保留 8 块 / **512 KiB** 给 JFFS2 `/overlay`）。
- 移除 PassWall + Lua 5.1 等 36 个冗余包后，预计节省 **~1.1–1.7 MiB** SquashFS 空间并降低 **~4–8 MB** 运行内存。
- `99-k2p-custom` 默认同时关闭软件与硬件流卸载（`flow_offloading='0'`、`flow_offloading_hw='0'`）以避免绕过 `nftables` TPROXY。
- `configs/k2p_packages.txt` 默认裁剪 IPv6 辅助包、`luci-app-package-manager`、`default-settings-chn`、`ubi-utils`、`block-mount` 与所有 OpenSSL 组件；如需 `opkg` 图形界面或 IPv6，可自行在清单中加回。
