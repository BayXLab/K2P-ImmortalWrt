#!/usr/bin/env bash
# 校验 K2P A1 原版 16MB 闪存镜像体积（Breed 0xA0000 布局），防止超限或导致无 overlay 可写空间
set -euo pipefail

BIN_DIR="${1:-bin/targets/ramips/mt7621}"
# K2P A1 (mt7621_phicomm_k2p.dts, 0xA0000 布局) firmware MTD 分区为 reg = <0xa0000 0xf60000>
# 0xf60000 = 16,121,856 bytes = 15.375 MiB = 246 × 64 KiB eraseblocks
PART_BYTES=16121856
ERASEBLOCK_BYTES=65536
# 安全硬上限设为 14.875 MiB (15,597,568 bytes = 238 blocks)，至少保留 512 KiB (8 blocks) 给 jffs2 overlay
MAX_BYTES=15597568
# 告警阈值设为 14.50 MiB (15,204,352 bytes = 232 blocks)，保留 896 KiB (14 blocks)
WARN_BYTES=15204352

if [ ! -d "$BIN_DIR" ]; then
    echo "ERROR: 固件目录不存在: $BIN_DIR"
    exit 1
fi

IMAGES=()
while IFS= read -r -d '' f; do
    IMAGES+=("$f")
done < <(find "$BIN_DIR" -maxdepth 1 -type f -name '*phicomm_k2p*sysupgrade.bin' -print0 | LC_ALL=C sort -z)

if [ "${#IMAGES[@]}" -eq 0 ]; then
    echo "ERROR: 未在 $BIN_DIR 中找到 phicomm_k2p sysupgrade.bin 固件！"
    ls -la "$BIN_DIR" || true
    exit 1
elif [ "${#IMAGES[@]}" -gt 1 ]; then
    echo "ERROR: 在 $BIN_DIR 中找到多个匹配的 sysupgrade.bin 固件，请清理后重试："
    printf '  - %s\n' "${IMAGES[@]}"
    exit 1
fi

IMAGE="${IMAGES[0]}"
SIZE_BYTES="$(stat -c%s "$IMAGE")"
if ! [[ "$SIZE_BYTES" =~ ^[0-9]+$ ]] || [ "$SIZE_BYTES" -le 0 ]; then
    echo "ERROR: 无法读取有效的固件大小: $IMAGE ($SIZE_BYTES)"
    exit 1
fi

TOTAL_BLOCKS=$(( PART_BYTES / ERASEBLOCK_BYTES ))
ALIGNED_BLOCKS=$(( (SIZE_BYTES + ERASEBLOCK_BYTES - 1) / ERASEBLOCK_BYTES ))
ALIGNED_BYTES=$(( ALIGNED_BLOCKS * ERASEBLOCK_BYTES ))
FREE_BLOCKS=$(( TOTAL_BLOCKS - ALIGNED_BLOCKS ))
FREE_BYTES=$(( PART_BYTES - ALIGNED_BYTES ))
FREE_KIB=$(( FREE_BYTES / 1024 ))

SIZE_MIB="$(awk -v b="$SIZE_BYTES" 'BEGIN {printf "%.2f", b / 1048576}')"
ALIGNED_MIB="$(awk -v b="$ALIGNED_BYTES" 'BEGIN {printf "%.2f", b / 1048576}')"
FREE_MIB="$(awk -v b="$FREE_BYTES" 'BEGIN {printf "%.2f", b / 1048576}')"
PART_MIB="$(awk -v b="$PART_BYTES" 'BEGIN {printf "%.3f", b / 1048576}')"
MAX_MIB="$(awk -v b="$MAX_BYTES" 'BEGIN {printf "%.3f", b / 1048576}')"
WARN_MIB="$(awk -v b="$WARN_BYTES" 'BEGIN {printf "%.2f", b / 1048576}')"

echo "==> 生成固件: $(basename "$IMAGE")"
echo "==> 分区上限: ${PART_MIB} MiB (${PART_BYTES} bytes, 0xf60000, ${TOTAL_BLOCKS} x 64 KiB blocks)"
echo "==> 固件大小: ${SIZE_MIB} MiB (${SIZE_BYTES} bytes)"
echo "==> 对齐占用: ${ALIGNED_MIB} MiB (${ALIGNED_BYTES} bytes, ${ALIGNED_BLOCKS} blocks)"
echo "==> 剩余空间: ${FREE_MIB} MiB (${FREE_KIB} KiB, ${FREE_BLOCKS} blocks 给 JFFS2 overlay)"

if [ "$ALIGNED_BYTES" -gt "$PART_BYTES" ]; then
    echo "ERROR: 固件对齐大小 (${ALIGNED_MIB} MiB) 超出 K2P A1 firmware 分区 (${PART_MIB} MiB / 0xf60000)！禁止刷入。"
    exit 1
elif [ "$ALIGNED_BYTES" -gt "$MAX_BYTES" ]; then
    echo "ERROR: 固件对齐大小 (${ALIGNED_MIB} MiB) 超过安全硬上限 (${MAX_MIB} MiB)，剩余 overlay 空间不足 512 KiB (8 blocks)！请精简 configs/k2p_a1_lite.config 中的软件包。"
    exit 1
elif [ "$ALIGNED_BYTES" -gt "$WARN_BYTES" ]; then
    echo "WARNING: 固件对齐大小已超过 ${WARN_MIB} MiB，剩余 overlay 可写空间偏小 (${FREE_KIB} KiB / ${FREE_BLOCKS} blocks)，建议酌情精简。"
else
    echo "OK: 固件体积健康，16MB 闪存 (0xf60000) 可安全刷入并保留充足的 overlay 空间。"
fi
