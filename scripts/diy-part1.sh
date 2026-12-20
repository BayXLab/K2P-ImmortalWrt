#!/usr/bin/env bash
# 在 ./scripts/feeds update 之前运行：注入 PassWall 源与本地自定义 packages/ 源
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_DIR="${1:-$PWD}"

cd "$OPENWRT_DIR"

echo "==> [diy-part1] 注入 feeds.conf.append ..."
if [ -f "$REPO_ROOT/feeds/feeds.conf.append" ]; then
    cat "$REPO_ROOT/feeds/feeds.conf.append" >> feeds.conf.default
fi

echo "==> [diy-part1] 挂载本地二次开发软件包目录: $REPO_ROOT/packages"
echo "src-link custom_packages $REPO_ROOT/packages" >> feeds.conf.default

echo "==> [diy-part1] 最终 feeds.conf.default:"
cat feeds.conf.default
