#!/usr/bin/env bash
# 在 ./scripts/feeds install 之后运行：打补丁、复制预置 files/、修正脚本权限
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
OPENWRT_DIR="${1:-$PWD}"

if [ ! -d "$OPENWRT_DIR" ] || [ ! -f "$OPENWRT_DIR/rules.mk" ]; then
    echo "ERROR: 无效的 OpenWrt 源码目录（缺少 rules.mk）: $OPENWRT_DIR"
    exit 1
fi

REAL_OPENWRT="$(cd "$OPENWRT_DIR" && pwd -P)"
if [ "$REAL_OPENWRT" = "$REPO_ROOT" ]; then
    echo "ERROR: OPENWRT_DIR 不能指向仓库根目录自身（避免误删 files/）: $REAL_OPENWRT"
    exit 1
fi

strip_crlf_if_text() {
    local f="$1"
    if LC_ALL=C grep -q $'\r' "$f" && grep -Iq '' "$f"; then
        sed -i 's/\r$//' "$f"
    fi
}

cd "$REAL_OPENWRT"

echo "==> [diy-part2] 修正自定义包内可执行权限与文本脚本换行符 ..."
if [ -d "$REPO_ROOT/packages" ]; then
    while IFS= read -r -d '' f; do
        chmod +x "$f"
        case "$f" in
            */root/etc/init.d/*|*/root/usr/libexec/rpcd/*)
                strip_crlf_if_text "$f"
                ;;
        esac
    done < <(find "$REPO_ROOT/packages" -type f \( -path "*/root/etc/init.d/*" -o -path "*/root/usr/libexec/rpcd/*" -o -path "*/root/usr/bin/*" \) -print0)
fi

echo "==> [diy-part2] 同步预置文件目录 files/ ..."
if [ -d "$REPO_ROOT/files" ]; then
    rm -rf "$REAL_OPENWRT/files"
    cp -a "$REPO_ROOT/files" "$REAL_OPENWRT/files"
    if [ -d "$REAL_OPENWRT/files/etc/uci-defaults" ]; then
        while IFS= read -r -d '' f; do
            chmod +x "$f"
            strip_crlf_if_text "$f"
        done < <(find "$REAL_OPENWRT/files/etc/uci-defaults" -type f -print0)
    fi
fi

echo "==> [diy-part2] 应用 patches/ 目录下的源码补丁（如有） ..."
if [ -d "$REPO_ROOT/patches" ]; then
    PATCHES=()
    while IFS= read -r -d '' p; do
        PATCHES+=("$p")
    done < <(find "$REPO_ROOT/patches" -maxdepth 1 -type f -name '*.patch' -print0 | LC_ALL=C sort -z)
    for p in "${PATCHES[@]}"; do
        if patch -p1 -R --dry-run -s -f < "$p" >/dev/null 2>&1; then
            echo "    Skipping already-applied patch: $(basename "$p")"
        else
            echo "    Applying patch: $(basename "$p")"
            patch -p1 -N -f < "$p"
        fi
    done
fi

echo "==> [diy-part2] 优化 sing-box 体积（-s -w + strip + 源码精简，禁用 UPX 以避免 K2P 128MB 内存下额外占用 ~20MB 运行内存） ..."
SINGBOX_MK="$REAL_OPENWRT/feeds/passwall_packages/sing-box/Makefile"
if [ ! -f "$SINGBOX_MK" ]; then
    echo "ERROR: 未找到 sing-box Makefile: $SINGBOX_MK"
    exit 1
fi

TRIM_SCRIPT="$REPO_ROOT/scripts/singbox-trim.sh"
if [ ! -f "$TRIM_SCRIPT" ]; then
    echo "ERROR: 未找到 singbox-trim.sh: $TRIM_SCRIPT"
    exit 1
fi
case "$TRIM_SCRIPT" in
    *$'\n'*|*$'\r'*)
        echo "ERROR: singbox-trim.sh 路径不能包含换行符"
        exit 1
        ;;
esac
# 转义为可安全嵌入 Makefile shell 配方单引号中的路径（先转义 '$' -> '$$'，再转义单引号）
TRIM_MAKE_SAFE="${TRIM_SCRIPT//\$/\$\$}"
TRIM_MAKE_SAFE="${TRIM_MAKE_SAFE//\'/\'\\\'\'}"

# 1. 追加 -s -w 去除 Go 符号表与调试信息（使用 += 保留上游 GO_PKG_LDFLAGS 如 -checklinkname=0，插在 golang-package.mk 之前）
if ! grep -qE '^[[:space:]]*GO_PKG_LDFLAGS[[:space:]]*\+=[[:space:]]*-s -w([[:space:]]|$)' "$SINGBOX_MK"; then
    tmp_mk="$(mktemp "$SINGBOX_MK.XXXXXX")"
    if awk '
        !done && /^include .*golang-package\.mk/ {
            print "GO_PKG_LDFLAGS += -s -w"
            print ""
            done = 1
        }
        { print }
        END { if (!done) exit 2 }
    ' "$SINGBOX_MK" > "$tmp_mk"; then
        mv "$tmp_mk" "$SINGBOX_MK"
    else
        rc=$?
        rm -f "$tmp_mk"
        echo "ERROR: 未在 $SINGBOX_MK 中找到 include ...golang-package.mk，无法注入 GO_PKG_LDFLAGS += -s -w (rc=$rc)"
        exit 1
    fi
fi

# 2. 在 Build/Prepare 阶段调用 singbox-trim.sh 裁剪冗余协议与子命令（保留 anytls/hysteria2/vless/trojan/vmess/ss）
if ! grep -q "singbox-trim.sh" "$SINGBOX_MK"; then
    if grep -qE '^[[:space:]]*define[[:space:]]+Build/Prepare([[:space:]]|$)' "$SINGBOX_MK"; then
        echo "ERROR: $SINGBOX_MK 已存在 define Build/Prepare，请手动合并 singbox-trim.sh 调用以免覆盖上游步骤！"
        exit 1
    fi
    tmp_mk="$(mktemp "$SINGBOX_MK.XXXXXX")"
    if TRIM="$TRIM_MAKE_SAFE" awk '
        !done && /^\$\(eval \$\(call GoBinPackage,sing-box\)\)/ {
            print "define Build/Prepare"
            print "\t$(call Build/Prepare/Default)"
            print "\tbash \047" ENVIRON["TRIM"] "\047 \"$(PKG_BUILD_DIR)\""
            print "endef"
            print ""
            done = 1
        }
        { print }
        END { if (!done) exit 2 }
    ' "$SINGBOX_MK" > "$tmp_mk"; then
        mv "$tmp_mk" "$SINGBOX_MK"
    else
        rc=$?
        rm -f "$tmp_mk"
        echo "ERROR: 未在 $SINGBOX_MK 中找到 GoBinPackage,sing-box 调用，无法注入 Build/Prepare (rc=$rc)"
        exit 1
    fi
fi

# 3. 仅执行 strip，不使用 UPX（Raw 文件交由 256KB SquashFS XZ 压缩，兼顾闪存体积与 MT7621A 随机分页解压性能）
if ! grep -q 'strip \$(1)/usr/bin/sing-box' "$SINGBOX_MK"; then
    tmp_mk="$(mktemp "$SINGBOX_MK.XXXXXX")"
    if awk '
        { print }
        !done && /^[[:space:]]*\$\(call GoPackage\/Package\/Install\/Bin,\$\(1\)\)/ {
            print "\t$(TARGET_CROSS)strip $(1)/usr/bin/sing-box"
            print "\tls -lh $(1)/usr/bin/sing-box"
            done = 1
        }
        END { if (!done) exit 2 }
    ' "$SINGBOX_MK" > "$tmp_mk"; then
        mv "$tmp_mk" "$SINGBOX_MK"
    else
        rc=$?
        rm -f "$tmp_mk"
        echo "ERROR: 未在 $SINGBOX_MK 中找到 GoPackage/Package/Install/Bin，无法注入 strip 步骤 (rc=$rc)"
        exit 1
    fi
fi
echo "    已应用 sing-box 精简 + -s -w + strip 补丁（无 UPX，256KB SquashFS XZ）。"

echo "==> [diy-part2] 精简 PassWall 预置 chnlist（1.4MB 文本，刷机后需按需在线更新规则） ..."
PW_CHNLIST="$REAL_OPENWRT/feeds/passwall_luci/luci-app-passwall/root/usr/share/passwall/rules/chnlist"
if [ -f "$PW_CHNLIST" ]; then
    : > "$PW_CHNLIST"
    echo "    已清空预置 chnlist（保留空文件兼容脚本）。"
else
    echo "WARN: 未找到 PassWall 预置 chnlist ($PW_CHNLIST)，跳过清空。"
fi

echo "==> [diy-part2] 定制完成。"
