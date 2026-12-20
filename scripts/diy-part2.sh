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

echo "==> [diy-part2] 定制完成。"
