#!/usr/bin/env bash
# 本地二次开发辅助脚本（在 WSL2 / Linux 环境下运行）
# 用法：
#   ./scripts/dev-local.sh push-luci [router_ip]     # 2秒热更新自定义 LuCI 前端与 RPCD 后端到在线 K2P 路由器
#   ./scripts/dev-local.sh init-tree [branch]        # 拉取 ImmortalWrt 源码到本地 immortalwrt/ 供本地单编 .ipk
#   ./scripts/dev-local.sh build-pkg [pkg_name]      # 本地快速单编指定软件包（首次会先编译 tools/toolchain）

set -euo pipefail

# 过滤 WSL2 继承的 /mnt/* 与含空白/空条目 PATH（避免破坏 OpenWrt find -execdir），同时保留用户 Linux 工具路径
sanitize_path() {
    local old_ifs="$IFS"
    local filtered=""
    local entry
    IFS=':'
    for entry in $PATH; do
        case "$entry" in
            ''|/mnt/*|*[[:space:]]*) continue ;;
            *) filtered="${filtered:+${filtered}:}${entry}" ;;
        esac
    done
    IFS="$old_ifs"
    export PATH="${filtered:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}"
}
sanitize_path

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
CMD="${1:-help}"
DEFAULT_BRANCH="${OPENWRT_BRANCH:-openwrt-24.10}"

usage() {
    echo "用法:"
    echo "  $0 push-luci [router_ip]   # 热更新 LuCI 插件到正在运行的 K2P（默认 192.168.6.1；不覆盖 UCI 配置且不编译 .lmo 翻译）"
    echo "  $0 init-tree [branch]      # 初始化本地 ImmortalWrt 编译树（默认 ${DEFAULT_BRANCH}，亦可通过 OPENWRT_BRANCH 指定）"
    echo "  $0 build-pkg [pkg_name]    # 单编自定义软件包（默认 luci-app-k2p-panel；首次编译会先构建 tools/toolchain）"
}

validate_router_host() {
    local host="$1"
    if [[ "$host" =~ ^\[[0-9A-Fa-f:%._-]+\]$ ]]; then
        SCP_HOST="$host"
        SSH_HOST="${host#[}"
        SSH_HOST="${SSH_HOST%]}"
    elif [[ "$host" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
        SCP_HOST="$host"
        SSH_HOST="$host"
    else
        echo "ERROR: 无效的路由器地址: $host（IPv6 字面量请使用方括号，如 [fd00::1]）" >&2
        exit 1
    fi
}

case "$CMD" in
    push-luci)
        ROUTER_IP="${2:-192.168.6.1}"
        validate_router_host "$ROUTER_IP"
        PKG_DIR="$REPO_ROOT/packages/luci-app-k2p-panel"
        RPCD_UC="$PKG_DIR/root/usr/share/rpcd/ucode/k2p_panel.uc"
        RPCD_SH="$PKG_DIR/root/usr/libexec/rpcd/luci.k2p_panel"

        echo "==> 正在热更新 luci-app-k2p-panel 到 root@${SSH_HOST} ..."
        if [ -f "$RPCD_UC" ]; then
            ssh "root@${SSH_HOST}" "mkdir -p /www/luci-static/resources/view /usr/share/rpcd/ucode /usr/share/luci/menu.d /usr/share/rpcd/acl.d /etc/init.d"
        elif [ -f "$RPCD_SH" ]; then
            ssh "root@${SSH_HOST}" "mkdir -p /www/luci-static/resources/view /usr/libexec/rpcd /usr/share/luci/menu.d /usr/share/rpcd/acl.d /etc/init.d"
        else
            echo "ERROR: 未找到 RPCD 后端脚本（期望 $RPCD_UC 或 $RPCD_SH）" >&2
            exit 1
        fi

        scp -O -r "$PKG_DIR/htdocs/luci-static/resources/view/k2p_panel" "root@${SCP_HOST}:/www/luci-static/resources/view/"
        scp -O "$PKG_DIR/root/usr/share/luci/menu.d/luci-app-k2p-panel.json" "root@${SCP_HOST}:/usr/share/luci/menu.d/"
        scp -O "$PKG_DIR/root/usr/share/rpcd/acl.d/luci-app-k2p-panel.json" "root@${SCP_HOST}:/usr/share/rpcd/acl.d/"
        scp -O "$PKG_DIR/root/etc/init.d/k2p_panel" "root@${SCP_HOST}:/etc/init.d/"

        if [ -f "$RPCD_UC" ]; then
            scp -O "$RPCD_UC" "root@${SCP_HOST}:/usr/share/rpcd/ucode/k2p_panel.uc"
            REMOTE_RPCD_CMD="rm -f /usr/libexec/rpcd/luci.k2p_panel && sed -i 's/\r$//' /usr/share/rpcd/ucode/k2p_panel.uc && chmod 644 /usr/share/rpcd/ucode/k2p_panel.uc"
        else
            scp -O "$RPCD_SH" "root@${SCP_HOST}:/usr/libexec/rpcd/luci.k2p_panel"
            REMOTE_RPCD_CMD="sed -i 's/\r$//' /usr/libexec/rpcd/luci.k2p_panel && chmod 755 /usr/libexec/rpcd/luci.k2p_panel"
        fi

        ssh "root@${SSH_HOST}" \
            "${REMOTE_RPCD_CMD} && sed -i 's/\r$//' /www/luci-static/resources/view/k2p_panel/* /usr/share/luci/menu.d/luci-app-k2p-panel.json /usr/share/rpcd/acl.d/luci-app-k2p-panel.json /etc/init.d/k2p_panel && chmod 755 /www/luci-static/resources/view/k2p_panel /etc/init.d/k2p_panel && chmod 644 /www/luci-static/resources/view/k2p_panel/* /usr/share/luci/menu.d/luci-app-k2p-panel.json /usr/share/rpcd/acl.d/luci-app-k2p-panel.json && rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache && /etc/init.d/rpcd restart && /etc/init.d/uhttpd restart"
        echo "==> 热更新完成！（未覆盖 /etc/config/k2p_panel，也未重新编译 po/zh_Hans/k2p_panel.po -> .lmo；请刷新浏览器页面）"
        ;;

    init-tree)
        BRANCH="${2:-$DEFAULT_BRANCH}"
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
        if [ -f .config ] && [ "${FORCE_CONFIG:-0}" != "1" ]; then
            echo "WARN: 检测到已有 immortalwrt/.config，已保留（如需强制覆盖请设置 FORCE_CONFIG=1）"
        else
            cp "$REPO_ROOT/configs/k2p_a1_lite.config" .config
        fi
        make defconfig
        echo "==> 本地 ImmortalWrt 源码树初始化完成：$REPO_ROOT/immortalwrt"
        ;;

    build-pkg)
        PKG="${2:-luci-app-k2p-panel}"
        if ! [[ "$PKG" =~ ^[A-Za-z0-9._+-]+$ ]]; then
            echo "ERROR: 无效的软件包名: $PKG" >&2
            exit 1
        fi
        if [ ! -d "$REPO_ROOT/immortalwrt" ] || [ ! -f "$REPO_ROOT/immortalwrt/rules.mk" ]; then
            echo "ERROR: 未找到本地编译树，请先运行: $0 init-tree" >&2
            exit 1
        fi
        cd "$REPO_ROOT/immortalwrt"
        make "package/${PKG}/compile" V=s
        echo "==> 单编完成，生成 ipk 位于："
        if [ -d bin/packages ]; then
            find bin/packages -type f -name "${PKG}_*.ipk" | LC_ALL=C sort
        fi
        ;;

    help|-h|--help)
        usage
        ;;

    *)
        echo "ERROR: 未知子命令: $CMD" >&2
        usage >&2
        exit 1
        ;;
esac
