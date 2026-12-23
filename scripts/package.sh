#!/usr/bin/env bash
set -euo pipefail

# Package compiled Image, DTB, and DTBO into ROM-agnostic deliverables:
#   1) AnyKernel3-vanitas-kernel-instantnoodlep-<kver>.zip (Image + dtb, preserves ROM ramdisk)
#   2) dtbo.img (standalone DTBO image, page_size=4096)
#   3) kernel.config (effective .config used for the build)
#   4) SHA256SUMS.txt

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

WORK_DIR="${WORK_DIR:-$HOME/vanitas-kernel-work}"
OUT_BUILD="${OUT_BUILD:-$WORK_DIR/out-build}"
REFS_DIR="${REFS_DIR:-$WORK_DIR/refs}"
TOOLS_DIR="${TOOLS_DIR:-$WORK_DIR/tools}"
DELIVER_DIR="${DELIVER_DIR:-$PROJECT_DIR/out}"

if [ -z "${MKDTBOIMG:-}" ]; then
  if [ -x "$TOOLS_DIR/libufdt/mkdtboimg.py" ]; then
    MKDTBOIMG="$TOOLS_DIR/libufdt/mkdtboimg.py"
  else
    MKDTBOIMG="/opt/tools/libufdt/mkdtboimg.py"
  fi
fi

AK3_REF="$REFS_DIR/AnyKernel3"
IMAGE_BIN="$OUT_BUILD/arch/arm64/boot/Image"
DTS_DIR="$OUT_BUILD/arch/arm64/boot/dts"
KREL="$(cat "$OUT_BUILD/include/config/kernel.release")"

if [ ! -f "$IMAGE_BIN" ]; then
  echo "[ERROR] Compiled kernel Image not found at $IMAGE_BIN" >&2
  exit 1
fi
if [ ! -f "$MKDTBOIMG" ]; then
  echo "[ERROR] mkdtboimg.py not found at $MKDTBOIMG" >&2
  exit 1
fi
if [ ! -d "$AK3_REF" ]; then
  echo "[ERROR] AnyKernel3 directory not found at $AK3_REF" >&2
  exit 1
fi

mkdir -p "$DELIVER_DIR"
WORK_STAGE="$(mktemp -d)"
trap 'rm -rf "$WORK_STAGE"' EXIT

echo "=== [1/3] Collecting DTB and building dtbo.img ==="
mapfile -t DTB_LIST < <(find "$DTS_DIR" -type f -name "*.dtb" | LC_ALL=C sort)
mapfile -t DTBO_LIST < <(find "$DTS_DIR" -type f -name "*.dtbo" | LC_ALL=C sort)

if [ "${#DTB_LIST[@]}" -eq 0 ]; then
  echo "[ERROR] No .dtb files found under $DTS_DIR" >&2
  exit 1
fi
if [ "${#DTBO_LIST[@]}" -eq 0 ]; then
  echo "[ERROR] No .dtbo files found under $DTS_DIR" >&2
  exit 1
fi

echo "DTB count: ${#DTB_LIST[@]}"
printf '  %s\n' "${DTB_LIST[@]}"
cat "${DTB_LIST[@]}" > "$WORK_STAGE/dtb"

echo "DTBO count: ${#DTBO_LIST[@]}"
printf '  %s\n' "${DTBO_LIST[@]}"
python3 "$MKDTBOIMG" create "$WORK_STAGE/dtbo.img" --page_size=4096 "${DTBO_LIST[@]}"

# Verify DTBO header magic (0xd7b7ab1e big-endian) and page_size (4096)
python3 - "$WORK_STAGE/dtbo.img" << 'PYEOF'
import struct, sys
with open(sys.argv[1], "rb") as f:
    magic, total_size, hdr_size, entry_size, entry_count, entries_offset, page_size, version = struct.unpack(">8I", f.read(32))
assert magic == 0xd7b7ab1e, f"Unexpected DTBO magic: 0x{magic:08x}"
assert entry_count > 0, "DTBO entry count is 0"
assert page_size == 4096, f"Unexpected DTBO page_size: {page_size} (expected 4096)"
print(f"[PASS] dtbo.img verified: magic=0x{magic:08x}, total_size={total_size} bytes, page_size={page_size}, entries={entry_count}")
PYEOF

echo "=== [2/3] Building AnyKernel3 zip (Image + dtb) ==="
AK3_STAGE="$WORK_STAGE/AnyKernel3"
cp -a "$AK3_REF" "$AK3_STAGE"
rm -rf "$AK3_STAGE/.git" "$AK3_STAGE/README.md" "$AK3_STAGE/modules" "$AK3_STAGE/patch" "$AK3_STAGE/ramdisk"
cp "$IMAGE_BIN" "$AK3_STAGE/Image"
cp "$WORK_STAGE/dtb" "$AK3_STAGE/dtb"

cat > "$AK3_STAGE/anykernel.sh" << AK3EOF
### AnyKernel3 Ramdisk Mod Script
## Vanitas Kernel for OnePlus 8 Pro (instantnoodlep / SM8250)
## Base: LineageOS 23.2 (Android 16) | SukiSU-Nova + SUSFS v2.4.0 + Native Freezer

### AnyKernel setup
properties() { '
kernel.string=Vanitas-Kernel-${KREL}
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=instantnoodlep
device.name2=OnePlus8Pro
device.name3=IN2020
device.name4=IN2023
device.name5=IN2025
supported.versions=16
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

# boot shell variables
BLOCK=boot;
IS_SLOT_DEVICE=1;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# import functions/variables and setup patching
. tools/ak3-core.sh;

# boot install (replace Image + dtb cleanly without modifying ROM ramdisk)
split_boot;
flash_boot;
## end boot install
AK3EOF

AK3_ZIP_NAME="AnyKernel3-vanitas-kernel-instantnoodlep-${KREL}.zip"
(cd "$AK3_STAGE" && zip -r9 "$WORK_STAGE/$AK3_ZIP_NAME" . -x '*.git*')

echo "=== Verifying AnyKernel3 zip integrity ==="
unzip -tq "$WORK_STAGE/$AK3_ZIP_NAME"
ZIP_ENTRIES="$(unzip -Z1 "$WORK_STAGE/$AK3_ZIP_NAME")"
for req in "Image" "dtb" "anykernel.sh" "META-INF/com/google/android/update-binary"; do
  if ! printf '%s\n' "$ZIP_ENTRIES" | grep -qx "$req"; then
    echo "[ERROR] Missing required entry '$req' inside $AK3_ZIP_NAME" >&2
    exit 1
  fi
done
echo "[PASS] AnyKernel3 zip verified: $AK3_ZIP_NAME"

echo "=== [3/3] Copying deliverables & generating SHA256SUMS ==="
rm -f "$DELIVER_DIR"/AnyKernel3-*.zip
cp "$WORK_STAGE/$AK3_ZIP_NAME" "$DELIVER_DIR/$AK3_ZIP_NAME"
cp "$WORK_STAGE/dtbo.img" "$DELIVER_DIR/dtbo.img"
cp "$OUT_BUILD/.config" "$DELIVER_DIR/kernel.config"

(
  cd "$DELIVER_DIR"
  sha256sum "$AK3_ZIP_NAME" dtbo.img kernel.config > SHA256SUMS.txt
  sha256sum -c SHA256SUMS.txt
)

if [ -f "$DELIVER_DIR/build-info.env" ]; then
  printf 'AK3_ZIP_NAME=%s\n' "$AK3_ZIP_NAME" >> "$DELIVER_DIR/build-info.env"
fi

echo "=== Deliverables ready in $DELIVER_DIR ==="
ls -lh "$DELIVER_DIR/$AK3_ZIP_NAME" "$DELIVER_DIR/dtbo.img" "$DELIVER_DIR/kernel.config" "$DELIVER_DIR/SHA256SUMS.txt"
cat "$DELIVER_DIR/SHA256SUMS.txt"
