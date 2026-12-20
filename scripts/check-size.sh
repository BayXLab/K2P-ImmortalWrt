#!/usr/bin/env bash
# 校验 K2P A1 原版 16MB 闪存镜像体积，防止超限或导致无 overlay 可写空间
set -euo pipefail

BIN_DIR="${1:-bin/targets/ramips/mt7621}"
# K2P A1 firmware MTD 分区约 0xfb0000 (16,449,536 bytes ≈ 15.68 MiB)
# 安全硬上限设为 15.2 MiB (15,938,355 bytes)，至少保留 ~500KB 给 jffs2 overlay
MAX_BYTES=15938355
WARN_BYTES=14680064 # 14.0 MiB

IMAGE="$(find "$BIN_DIR" -maxdepth 1 -type f -name '*phicomm_k2p*sysupgrade.bin' | head -n 1 || true)"

if [ -z "$IMAGE" ]; then
    echo "ERROR: 未在 $BIN_DIR 中找到 phicomm_k2p sysupgrade.bin 固件！"
    ls -la "$BIN_DIR" || true
    exit 1
fi

SIZE_BYTES="$(stat -c%s "$IMAGE")"
SIZE_MIB="$(awk "BEGIN {printf \"%.2f\", $SIZE_BYTES / 1048576}")"

echo "==> 生成固件: $(basename "$IMAGE")"
echo "==> 固件大小: ${SIZE_MIB} MiB (${SIZE_BYTES} bytes)"

if [ "$SIZE_BYTES" -gt "$MAX_BYTES" ]; then
    echo "ERROR: 固件体积 (${SIZE_MIB} MiB) 超过 K2P 16MB 安全上限 (15.20 MiB)！请精简 configs/k2p_a1_lite.config 中的软件包。"
    exit 1
elif [ "$SIZE_BYTES" -gt "$WARN_BYTES" ]; then
    echo "WARNING: 固件体积已超过 14.00 MiB，剩余 overlay 可写空间偏小，建议酌情精简。"
else
    echo "OK: 固件体积健康，16MB 闪存可安全刷入并保留充足的 overlay 空间。"
fi
