#!/usr/bin/env bash
# 在 ./scripts/feeds install 之后运行：打补丁、复制预置 files/、修正脚本权限
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_DIR="${1:-$PWD}"

cd "$OPENWRT_DIR"

echo "==> [diy-part2] 修正自定义包内可执行权限与换行符 ..."
find "$REPO_ROOT/packages" -type f \( -path "*/root/etc/init.d/*" -o -path "*/root/usr/libexec/rpcd/*" -o -path "*/root/usr/bin/*" \) -exec chmod +x {} \; -exec sed -i 's/\r$//' {} \;

echo "==> [diy-part2] 同步预置文件目录 files/ ..."
if [ -d "$REPO_ROOT/files" ]; then
    rm -rf "$OPENWRT_DIR/files"
    cp -a "$REPO_ROOT/files" "$OPENWRT_DIR/files"
    find "$OPENWRT_DIR/files/etc/uci-defaults" -type f -exec chmod +x {} \; -exec sed -i 's/\r$//' {} \; 2>/dev/null || true
fi

echo "==> [diy-part2] 应用 patches/ 目录下的源码补丁（如有） ..."
shopt -s nullglob
for p in "$REPO_ROOT"/patches/*.patch; do
    echo "    Applying patch: $(basename "$p")"
    patch -p1 < "$p"
done
shopt -u nullglob

echo "==> [diy-part2] 优化 sing-box 体积（strip + UPX LZMA 压缩，适配 K2P 16MB 闪存） ..."
SINGBOX_MK="$OPENWRT_DIR/feeds/passwall_packages/sing-box/Makefile"
if [ -f "$SINGBOX_MK" ]; then
    # 注入 -s -w 去除 Go 符号表与调试信息
    if ! grep -q "GO_PKG_LDFLAGS:=-s -w" "$SINGBOX_MK"; then
        sed -i '/GO_PKG_LDFLAGS_X:=/a GO_PKG_LDFLAGS:=-s -w' "$SINGBOX_MK"
    fi
    # 禁用 OpenWrt 对已 UPX 压缩二进制的二次 strip（防止损坏 UPX 头）
    if ! grep -q "^RSTRIP:=:" "$SINGBOX_MK"; then
        sed -i '/^include \$(INCLUDE_DIR)\/package.mk/a RSTRIP:=:' "$SINGBOX_MK"
    fi
    # 在 Build/Prepare 阶段调用 singbox-trim.sh 裁剪冗余协议与子命令（保留 anytls/hysteria2/vless/trojan/vmess/ss）
    if ! grep -q "singbox-trim.sh" "$SINGBOX_MK"; then
        awk -v trim="$REPO_ROOT/scripts/singbox-trim.sh" '
            /^\$\(eval \$\(call GoBinPackage,sing-box\)\)/ {
                print "define Build/Prepare"
                print "\t$(call Build/Prepare/Default)"
                print "\tbash " trim " $(PKG_BUILD_DIR)"
                print "endef"
                print ""
            }
            { print }
        ' "$SINGBOX_MK" > "$SINGBOX_MK.tmp" && mv "$SINGBOX_MK.tmp" "$SINGBOX_MK"
    fi
    # 在 install 阶段先 strip 再执行 upx --lzma --best 压缩（使用新版 upx 5.x）
    if ! grep -q "upx --lzma" "$SINGBOX_MK"; then
        sed -i '/\$(call GoPackage\/Package\/Install\/Bin,\$(1))/a \\t$(TARGET_CROSS)strip $(1)/usr/bin/sing-box || true\n\tls -lh $(1)/usr/bin/sing-box\n\tif command -v upx >/dev/null 2>&1; then upx --lzma --best $(1)/usr/bin/sing-box && upx -t $(1)/usr/bin/sing-box && ls -lh $(1)/usr/bin/sing-box; fi' "$SINGBOX_MK"
    fi
    echo "    已应用 sing-box strip + UPX 补丁。"
fi

echo "==> [diy-part2] 精简 PassWall 预置 chnlist（1.4MB 文本，刷机后可按需在线更新规则） ..."
PW_CHNLIST="$OPENWRT_DIR/feeds/passwall_luci/luci-app-passwall/root/usr/share/passwall/rules/chnlist"
if [ -f "$PW_CHNLIST" ]; then
    : > "$PW_CHNLIST"
    echo "    已清空预置 chnlist（保留空文件兼容脚本）。"
fi

echo "==> [diy-part2] 定制完成。"
