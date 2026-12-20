#!/usr/bin/env bash
# 在 ./scripts/feeds update 之前运行：注入 PassWall 源与本地自定义 packages/ 源
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
OPENWRT_DIR="${1:-$PWD}"

case "$REPO_ROOT" in
    *[[:space:]]*)
        echo "ERROR: 仓库路径包含空白字符，OpenWrt src-link 不支持: $REPO_ROOT"
        exit 1
        ;;
esac

if [ ! -d "$OPENWRT_DIR" ] || [ ! -f "$OPENWRT_DIR/feeds.conf.default" ]; then
    echo "ERROR: 无效的 OpenWrt 源码目录（缺少 feeds.conf.default）: $OPENWRT_DIR"
    exit 1
fi

cd "$OPENWRT_DIR"

upsert_feed_line() {
    local line="$1"
    local feed_name
    feed_name="$(awk '{print $2}' <<< "$line")"
    if [ -z "$feed_name" ]; then
        echo "ERROR: 无法解析 feed 名称: $line"
        exit 1
    fi
    if grep -qxF "$line" feeds.conf.default; then
        return 0
    fi
    local tmp
    tmp="$(mktemp feeds.conf.default.XXXXXX)"
    if awk -v name="$feed_name" '!( $1 ~ /^src-/ && $2 == name )' feeds.conf.default > "$tmp"; then
        if [ -s "$tmp" ] && [ "$(tail -c 1 "$tmp" | wc -l)" -eq 0 ]; then
            printf '\n' >> "$tmp"
        fi
        printf '%s\n' "$line" >> "$tmp"
        mv "$tmp" feeds.conf.default
    else
        rm -f "$tmp"
        exit 1
    fi
}

echo "==> [diy-part1] 注入 feeds.conf.append ..."
if [ -f "$REPO_ROOT/feeds/feeds.conf.append" ]; then
    while IFS= read -r raw_line || [ -n "$raw_line" ]; do
        line="${raw_line%$'\r'}"
        case "$line" in
            ''|'#'*) continue ;;
            src-*) upsert_feed_line "$line" ;;
            *)
                echo "WARN: 忽略未知 feed 行: $line"
                ;;
        esac
    done < "$REPO_ROOT/feeds/feeds.conf.append"
fi

echo "==> [diy-part1] 挂载本地二次开发软件包目录: $REPO_ROOT/packages"
upsert_feed_line "src-link custom_packages $REPO_ROOT/packages"

echo "==> [diy-part1] 最终 feeds.conf.default:"
cat feeds.conf.default
