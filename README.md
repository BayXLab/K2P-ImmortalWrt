# 斐讯 K2P A1 定制软路由（ImmortalWrt 24.10 二次开发工程）

专为 **斐讯 K2P A1 原版硬件（MT7621A / MT7615DN / 16MB 闪存 / 128MB 内存 / Breed 引导）** 打造的极轻量 ImmortalWrt 24.10 软路由与 **LuCI 二次开发工程**。

## 核心特性

- **现代稳定底座**：基于 `ImmortalWrt 24.10`（`ramips/mt7621`, `phicomm_k2p`，`fw4 / nftables` 架构，开源 `mt76` 无线驱动，全量 `mbedTLS` 移除 OpenSSL，**256KB SquashFS XZ** 块，**禁用 UPX** 避免在 128MB 内存下锁定 ~24MB Shmem）。
- **全协议单内核透明代理**：内置 `luci-app-passwall`（nftables TPROXY），**仅启用单内核 `sing-box`（v1.14.10，Go 26.x 工具链编译，`scripts/singbox-trim.sh` 源码精简 + strip）** + `chinadns-ng`，一个内核通吃 **AnyTLS / Hysteria2 / VLESS / Trojan / VMess / Shadowsocks**。构建时自动清空 PassWall 预置 `chnlist`（刷机后按需在线更新规则），并裁剪非必需默认包与 IPv6 辅助组件。
- **开箱即用的二次开发模板**：内置完整自定义 LuCI Web 插件 `packages/luci-app-k2p-panel/`（OpenWrt 24.10 客户端 JS 视图 + 原生 **`ucode` RPCD 后端** `k2p_panel.uc`（零子进程开销）+ UCI 配置 + procd 服务触发器 + 中文国际化）。
- **双轨构建与热更新调试**：
  - GitHub Actions 固定 commit SHA 可复现云编译，自动执行 **K2P A1 `0xf60000` 闪存分区安全体积校验** 与 `defconfig` 关键项断言，支持按标签 / 手动触发发布 Release。
  - 本地 `scripts/dev-local.sh push-luci` 支持 **2 秒热更新** LuCI 页面与 `ucode` 后端到在线 K2P 路由器，无需反复全量编译。

---

## 目录结构

```text
.
├── .github/workflows/build-k2p.yml        # GitHub Actions 可复现云编译（SHA 固定、最小权限、体积校验、独立 release job）
├── configs/k2p_a1_lite.config             # K2P A1 16MB 精简固件配置（256KB SquashFS、mbedTLS、zh_Hans）
├── feeds/feeds.conf.append                # 追加固定 commit SHA 的 PassWall 源
├── files/etc/uci-defaults/99-k2p-custom   # 首次开机初始化脚本（192.168.6.1、Wi-Fi 默认关闭、关闭流卸载）
├── packages/luci-app-k2p-panel/           # 自定义 LuCI Web 插件二次开发模板
│   ├── Makefile                           # OpenWrt 包定义（含 conffiles 与 Apache-2.0 声明）
│   ├── htdocs/.../view/k2p_panel/         # 前端页面：overview.js（看板）、settings.js（UCI 表单）
│   ├── po/zh_Hans/k2p_panel.po            # 中文翻译（需 CONFIG_LUCI_LANG_zh_Hans=y）
│   └── root/
│       ├── etc/config/k2p_panel           # 默认 UCI 配置文件
│       ├── etc/init.d/k2p_panel           # procd 后台服务脚本（保存配置自动重载）
│       └── usr/share/
│           ├── luci/menu.d/               # LuCI 菜单声明
│           └── rpcd/
│               ├── acl.d/                 # RPCD 最小权限 ACL 声明
│               └── ucode/k2p_panel.uc     # 原生 ucode RPCD 后端 API（status / run_action）
├── patches/                               # 源码自定义补丁目录（按 LC_ALL=C 顺序以 -p1 应用 *.patch）
└── scripts/
    ├── diy-part1.sh                       # 挂载 PassWall 与本地 packages/ 源（幂等）
    ├── diy-part2.sh                       # 合并 files/、修复权限、应用 patches/、sing-box 精简/strip、清空 chnlist
    ├── singbox-trim.sh                    # 精简 sing-box 协议与 CLI 子命令（无 UPX）
    ├── check-size.sh                      # 0xf60000 (16,121,856 B) 闪存分区对齐体积校验
    └── dev-local.sh                       # 本地 WSL2/Linux 热更新 & 单编 .ipk 脚本
```

---

## 一、GitHub Actions 云编译出固件

1. 在 GitHub 新建仓库并推送本项目：
   ```bash
   git init
   git add .
   git commit -m "init: K2P A1 ImmortalWrt 24.10 custom firmware"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<你的仓库名>.git
   git push -u origin main
   ```
2. 推送到 `main` 或 `master` 分支且改动命中 `paths:`（`configs/**`、`feeds/**`、`files/**`、`packages/**`、`patches/*.patch`、`scripts/**`、`.github/workflows/build-k2p.yml`）时自动触发编译；也可在 **Actions** 页面手动运行 **Build Phicomm K2P A1 ImmortalWrt**。
   - **Release 发布策略**：仅在推送 `v*` / `k2p-*` Git 标签，或手动触发且勾选 `release_tag=true` 时，才会由独立的 `release` job 创建 GitHub Release。
3. 编译完成后，在 **Releases** 或本次运行底部的 **Artifacts** 中下载：
   - `immortalwrt-ramips-mt7621-phicomm_k2p-squashfs-sysupgrade.bin`（Breed 升级 / 刷机）
   - `immortalwrt-ramips-mt7621-phicomm_k2p-initramfs-kernel.bin`（应急恢复，若生成）
   - `sha256sums`（仅针对 `output/` 内产物重新生成）
   - `config.buildinfo` / `diffconfig`（实际生效配置，用于复现与排障）
   - `luci-app-k2p-panel*.ipk`

> **提示**：CI 已使用 `actions/cache` 缓存 `immortalwrt/dl`，并固定 `immortalwrt`、Go `26.x`、`openwrt-passwall-packages`、`openwrt-passwall` 与全部 GitHub Actions 的 commit SHA；首次冷编译约 40–60 分钟。

---

## 二、Breed 刷机与初始登录

1. 电脑网线直连 K2P 的 **LAN 口**，按住机身复位键通电约 5 秒，浏览器访问 `http://192.168.1.1` 进入 **Breed Web 恢复控制台**。
2. 左侧选择 **固件更新** -> 勾选 **固件** -> 选择下载的 `*-phicomm_k2p-squashfs-sysupgrade.bin` -> **闪存布局务必选择 斐讯（0xA0000）** -> 点击上传并更新。
3. 等待重启完成后（约 1–2 分钟），**务必使用网线连接 LAN 口**：
   - **管理后台**：`http://192.168.6.1` 或 `https://192.168.6.1`（`luci-ssl` 自签名证书）
   - **账号**：`root`（首次**无密码**，请登录后立即在「系统 -> 管理权」设置强密码）
   - **无线网络**：出于安全考虑，**首次开机默认关闭全部无线射频（`disabled='1'`）**，请先设置 `root` 密码并配置 Wi-Fi 加密方式与密钥后，再手动开启无线。
   - **自定义面板入口**：顶部菜单 **服务 -> K2P 控制面板**
   - **透明代理入口**：顶部菜单 **服务 -> PassWall**

---

## 三、LuCI Web 二次开发指南

### 1. 修改前端页面 / 后台接口
- **新增或修改前端视图**：编辑 `packages/luci-app-k2p-panel/htdocs/luci-static/resources/view/k2p_panel/overview.js` 或 `settings.js`。
- **新增后端 ubus API**：编辑 `packages/luci-app-k2p-panel/root/usr/share/rpcd/ucode/k2p_panel.uc`，并在 `root/usr/share/rpcd/acl.d/luci-app-k2p-panel.json` 中放行新方法名。
- **修改后台逻辑/守护进程**：编辑 `packages/luci-app-k2p-panel/root/etc/init.d/k2p_panel`。
- **新增独立软件包**：直接在 `packages/` 下新建目录与 `Makefile`，并在 `configs/k2p_a1_lite.config` 中追加 `CONFIG_PACKAGE_<包名>=y`。

### 2. 本地 2 秒热更新调试（推荐）
在 WSL2 / Linux 终端中，直接把改好的 LuCI 页面与 `ucode` 后端推送到正在运行的 K2P：
```bash
chmod +x scripts/dev-local.sh
./scripts/dev-local.sh push-luci 192.168.6.1
```
刷新浏览器即可立即看到效果，无需等待云编译。

> **说明**：`push-luci` 会同步 JS 视图、`k2p_panel.uc`（并清理旧版 `/usr/libexec/rpcd/luci.k2p_panel`）、`menu.d`、`acl.d` 和 `init.d/k2p_panel`，但**不会**覆盖 `/etc/config/k2p_panel`、不会编译/推送 `po/`（`.lmo` 翻译文件），也不会执行 `/etc/init.d/k2p_panel enable|restart`。

### 3. 在路由器 SSH 中调试 RPCD 接口
```bash
ubus list luci.k2p_panel
ubus call luci.k2p_panel status
ubus call luci.k2p_panel run_action '{"action":"reload_panel"}'
```

---

## 四、16MB 闪存与透明代理说明

- K2P A1 在 Breed `0xA0000` 布局下，`firmware` MTD 分区为 `0xf60000`（**16,121,856 bytes = 15.375 MiB**，共 246 个 64 KiB 擦除块）。
- `scripts/check-size.sh` 会按 64 KiB 擦除块向上取整校验：警告阈值 **14.50 MiB**（`15,204,352` B），硬上限 **14.875 MiB**（`15,597,568` B，至少为 JFFS2 `/overlay` 保留 8 个块 / **512 KiB**）。
- 当前 v3（256KB SquashFS、无 UPX、`sing-box 1.14.10`）镜像实测为 **14.75 MiB**（`15,467,584` B，237 块，对齐后剩余 9 块 / **576 KiB**），新增插件或中文语言包（`zh_Hans`）后请务必关注 `check-size.sh` 报告。
- 为确保 `fw4 / nftables` TPROXY 透明代理正常接管流量，`files/etc/uci-defaults/99-k2p-custom` 默认同时关闭软件与硬件流卸载（`flow_offloading='0'`、`flow_offloading_hw='0'`）。
- 为节省 16MB 闪存空间，默认配置已裁剪 IPv6 辅助包（`ipv6helper`、`luci-proto-ipv6`、`odhcpd-ipv6only`、`odhcp6c`）与 `default-settings-chn`；如需 IPv6 或自定义软件源镜像，请在 `configs/k2p_a1_lite.config` 中调整。
