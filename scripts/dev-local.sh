#!/usr/bin/env bash
# 本地二次开发辅助脚本（在 WSL2 / Linux 环境下运行）
# 用法：
#   ./scripts/dev-local.sh push-luci [router_ip]   # 2秒热更新自定义 LuCI 前端与 RPCD 后端到在线 K2P 路由器
#   ./scripts/dev-local.sh init-tree               # 拉取 ImmortalWrt 24.10 源码到本地 immortalwrt/ 供本地单编 .ipk
#   ./scripts/dev-local.sh build-pkg <pkg_name>    # 本地快速单编指定软件包（如 luci-app-k2p-panel）

set -euo pipefail

# Avoid WSL2 inheriting Windows PATH entries containing spaces/relative paths (breaks OpenWrt find -execdir)
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CMD="${1:-help}"
BRANCH="openwrt-24.10"

case "$CMD" in
    push-luci)
        ROUTER_IP="${2:-192.168.6.1}"
        PKG_DIR="$REPO_ROOT/packages/luci-app-k2p-panel"
        echo "==> 正在热更新 luci-app-k2p-panel 到 root@${ROUTER_IP} ..."
        scp -O -r "$PKG_DIR/htdocs/luci-static/resources/view/k2p_panel" "root@${ROUTER_IP}:/www/luci-static/resources/view/"
        scp -O "$PKG_DIR/root/usr/libexec/rpcd/luci.k2p_panel" "root@${ROUTER_IP}:/usr/libexec/rpcd/"
        scp -O "$PKG_DIR/root/usr/share/luci/menu.d/luci-app-k2p-panel.json" "root@${ROUTER_IP}:/usr/share/luci/menu.d/"
        scp -O "$PKG_DIR/root/usr/share/rpcd/acl.d/luci-app-k2p-panel.json" "root@${ROUTER_IP}:/usr/share/rpcd/acl.d/"
        scp -O "$PKG_DIR/root/etc/init.d/k2p_panel" "root@${ROUTER_IP}:/etc/init.d/"
        ssh "root@${ROUTER_IP}" "chmod +x /usr/libexec/rpcd/luci.k2p_panel /etc/init.d/k2p_panel && rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache && /etc/init.d/rpcd restart && /etc/init.d/uhttpd restart"
        echo "==> 热更新完成！刷新浏览器页面即可看到最新效果。"
        ;;

    init-tree)
        if [ ! -d "$REPO_ROOT/immortalwrt" ]; then
            git clone --depth 1 -b "$BRANCH" https://github.com/immortalwrt/immortalwrt.git "$REPO_ROOT/immortalwrt"
        fi
        bash "$REPO_ROOT/scripts/diy-part1.sh" "$REPO_ROOT/immortalwrt"
        cd "$REPO_ROOT/immortalwrt"
        ./scripts/feeds update -a
        rm -rf feeds/packages/lang/golang
        git clone --depth 1 -b 26.x https://github.com/sbwml/packages_lang_golang feeds/packages/lang/golang
        rm -rf feeds/packages/net/sing-box feeds/luci/applications/luci-app-passwall
        ./scripts/feeds update -i
        ./scripts/feeds install -a
        ./scripts/feeds install -a -f -p passwall_packages
        ./scripts/feeds install -a -f -p passwall_luci
        bash "$REPO_ROOT/scripts/diy-part2.sh" "$REPO_ROOT/immortalwrt"
        cp "$REPO_ROOT/configs/k2p_a1_lite.config" .config
        make defconfig
        echo "==> 本地 ImmortalWrt 源码树初始化完成：$REPO_ROOT/immortalwrt"
        ;;

    build-pkg)
        PKG="${2:-luci-app-k2p-panel}"
        cd "$REPO_ROOT/immortalwrt"
        make "package/${PKG}/compile" V=s
        echo "==> 单编完成，生成 ipk 位于："
        find bin/packages -name "${PKG}*.ipk"
        ;;

    *)
        echo "用法:"
        echo "  $0 push-luci [router_ip]   # 热更新 LuCI 插件到正在运行的 K2P（默认 192.168.6.1）"
        echo "  $0 init-tree               # 初始化本地 ImmortalWrt 24.10 编译树"
        echo "  $0 build-pkg [pkg_name]    # 单编自定义软件包（默认 luci-app-k2p-panel）"
        ;;
esac
