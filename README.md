# 斐讯 K2P A1 定制软路由（ImmortalWrt 24.10 二次开发工程）

专为 **斐讯 K2P A1 原版硬件（MT7621A / MT7615DN / 16MB 闪存 / 128MB 内存 / Breed 引导）** 打造的极轻量 ImmortalWrt 24.10 软路由与 **LuCI 二次开发工程**。

## 核心特性

- **现代稳定底座**：基于 `ImmortalWrt 24.10`（`ramips/mt7621`, `phicomm_k2p`，`fw4 / nftables` 架构，开源 `mt76` 无线驱动）。
- **全协议单内核透明代理**：内置 `luci-app-passwall`（nftables TPROXY），**仅启用单内核 `sing-box`（v1.12+）** + `chinadns-ng`，一个内核通吃 **AnyTLS / Hysteria2 / VLESS / Trojan / VMess**，并剔除 Xray/SS-Rust/Trojan-Plus/Haproxy 等冗余组件，确保在 16MB 闪存与 128MB 内存下流畅运行并保留充足的 `overlay` 可写空间。
- **开箱即用的二次开发模板**：内置完整自定义 LuCI Web 插件 `packages/luci-app-k2p-panel/`（现代 OpenWrt 24.10 客户端 JS 视图 + RPCD ubus 后端接口 + UCI 配置 + procd 服务触发器 + 中文国际化）。
- **双轨构建与热更新调试**：
  - GitHub Actions 一键云编译，自动执行 **16MB 闪存安全体积校验** 并发布 Release。
  - 本地 `scripts/dev-local.sh push-luci` 支持 **2 秒热更新** LuCI 页面和后端脚本到在线 K2P 路由器，无需反复全量编译。

---

## 目录结构

```text
.
├── .github/workflows/build-k2p.yml        # GitHub Actions 自动云编译（带 16MB 体积校验）
├── configs/k2p_a1_lite.config             # K2P A1 16MB 精简固件配置
├── feeds/feeds.conf.append                # 追加 PassWall 源
├── files/etc/uci-defaults/99-k2p-custom   # 首次开机自动初始化脚本（默认 IP 192.168.6.1 等）
├── packages/luci-app-k2p-panel/           # 自定义 LuCI Web 插件二次开发模板
│   ├── Makefile                           # OpenWrt 包编译定义
│   ├── htdocs/.../view/k2p_panel/         # 前端页面：overview.js（看板）、settings.js（UCI 表单）
│   ├── po/zh_Hans/k2p_panel.po            # 中文翻译
│   └── root/
│       ├── etc/config/k2p_panel           # 默认 UCI 配置文件
│       ├── etc/init.d/k2p_panel           # procd 后台服务脚本（保存配置自动重载）
│       ├── usr/libexec/rpcd/luci.k2p_panel# RPCD ubus 后端 API（status / run_action）
│       └── usr/share/{luci,rpcd}/         # LuCI 菜单与 ACL 权限声明
├── patches/                               # 源码自定义补丁目录（自动按顺序应用 *.patch）
└── scripts/
    ├── diy-part1.sh                       # 挂载 PassWall 与本地 packages/ 源
    ├── diy-part2.sh                       # 合并 files/、修复权限、应用 patches/
    ├── check-size.sh                      # 16MB 闪存安全体积检查（硬上限 15.20 MiB）
    └── dev-local.sh                       # 本地 WSL2/Linux 热更新 & 单编 .ipk 脚本
```

---

## 一、GitHub Actions 云编译出固件

1. 在 GitHub 新建一个仓库，将本项目推送上去：
   ```bash
   git init
   git add .
   git commit -m "init: K2P A1 ImmortalWrt 24.10 custom firmware"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<你的仓库名>.git
   git push -u origin main
   ```
2. 打开 GitHub 仓库的 **Actions** 页面，运行 **Build Phicomm K2P A1 ImmortalWrt**（推送到 `main` 时也会自动触发）。
3. 编译完成（约 40–60 分钟）后，在仓库右侧 **Releases** 或本次运行底部的 **Artifacts** 中下载：
   - `immortalwrt-ramips-mt7621-phicomm_k2p-squashfs-sysupgrade.bin`

---

## 二、Breed 刷机与初始登录

1. 电脑网线直连 K2P 的 **LAN 口**，按住机身复位键通电约 5 秒，浏览器访问 `http://192.168.1.1` 进入 **Breed Web 恢复控制台**。
2. 左侧选择 **固件更新** -> 勾选 **固件** -> 选择刚下载的 `*-phicomm_k2p-squashfs-sysupgrade.bin` -> 闪存布局选 **斐讯（0xA0000）** -> 点击上传并更新。
3. 等待重启完成后（约 1–2 分钟）：
   - **管理后台**：`http://192.168.6.1`
   - **账号**：`root`（首次无密码，请登录后立即在「系统 -> 管理权」设置密码）
   - **自定义面板入口**：顶部菜单 **服务 -> K2P 控制面板**
   - **透明代理入口**：顶部菜单 **服务 -> PassWall**

---

## 三、LuCI Web 二次开发指南

### 1. 修改前端页面 / 后台接口
- **新增或修改前端视图**：编辑 `packages/luci-app-k2p-panel/htdocs/luci-static/resources/view/k2p_panel/overview.js` 或 `settings.js`。
- **新增后端 ubus API**：编辑 `packages/luci-app-k2p-panel/root/usr/libexec/rpcd/luci.k2p_panel`，并在 `root/usr/share/rpcd/acl.d/luci-app-k2p-panel.json` 中放行新方法名。
- **修改后台逻辑/守护进程**：编辑 `packages/luci-app-k2p-panel/root/etc/init.d/k2p_panel`。
- **新增独立软件包**：直接在 `packages/` 下新建目录与 `Makefile`，并在 `configs/k2p_a1_lite.config` 中追加 `CONFIG_PACKAGE_<包名>=y`。

### 2. 本地 2 秒热更新调试（推荐）
在 WSL2 / Linux 终端中，直接把改好的 LuCI 页面与 RPCD 脚本推送到正在运行的 K2P：
```bash
chmod +x scripts/dev-local.sh
./scripts/dev-local.sh push-luci 192.168.6.1
```
刷新浏览器即可立即看到效果，无需等待云编译。

### 3. 在路由器 SSH 中调试 RPCD 接口
```bash
ubus list luci.k2p_panel
ubus call luci.k2p_panel status
ubus call luci.k2p_panel run_action '{"action":"reload_panel"}'
```

---

## 四、16MB 闪存优化提示

- 如需新增其他插件，请始终留意 Actions 日志中的 `check-size.sh` 体积报告，确保最终 `sysupgrade.bin` 控制在 **14.5 MiB 以内**，给 `/overlay` 留足配置与运行空间。
- K2P 启用透明代理时，已在 `files/etc/uci-defaults/99-k2p-custom` 中默认关闭硬件流卸载（`flow_offloading_hw='0'`）并保留软件流卸载（`flow_offloading='1'`），以兼顾转发性能与 nftables TPROXY 兼容性。
