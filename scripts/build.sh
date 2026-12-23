#!/usr/bin/env bash
set -euo pipefail

# Vanitas Kernel (OnePlus 8 Pro / instantnoodlep / SM8250) reproducible build script
# Runs inside GitHub Actions Ubuntu runner, Docker, or WSL2.
# Base: LineageOS/android_kernel_oneplus_sm8250 (lineage-23.2, Linux 4.19)
# Root: SukiSU-Nova (builtin-new) + SUSFS v2.4.0 (4.19 backport)
# Tombstone: Native cgroup v2 freezer + BINDER_FREEZE

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# Load pinned upstream revisions
# shellcheck source=../versions.env
source "$PROJECT_DIR/versions.env"

WORK_DIR="${WORK_DIR:-$HOME/vanitas-kernel-work}"
SRC_DIR="${SRC_DIR:-$WORK_DIR/src/kernel_oneplus_sm8250}"
OUT_BUILD="${OUT_BUILD:-$WORK_DIR/out-build}"
REFS_DIR="${REFS_DIR:-$WORK_DIR/refs}"
TOOLS_DIR="${TOOLS_DIR:-$WORK_DIR/tools}"
DELIVER_DIR="${DELIVER_DIR:-$PROJECT_DIR/out}"

# Ref resolution: "pinned" (default), "latest" (branch HEAD), or explicit branch/tag/40-char SHA
KERNEL_REF="${KERNEL_REF:-pinned}"
SUKISU_REF="${SUKISU_REF:-pinned}"
AK3_REF="${AK3_REF:-pinned}"

# Optional build toggles (defaults match configs/custom.config)
# Note: Use KERNEL_LOCALVERSION (and unset LOCALVERSION) because Linux Kbuild
# automatically appends an exported LOCALVERSION env var on top of CONFIG_LOCALVERSION.
KERNEL_LOCALVERSION="${KERNEL_LOCALVERSION:--Vanitas}"
unset LOCALVERSION
SUSFS_ENABLE_LOG="${SUSFS_ENABLE_LOG:-false}"
KSU_DEBUG="${KSU_DEBUG:-false}"
CLEAN_RESET="${CLEAN_RESET:-1}"
SKIP_FETCH="${SKIP_FETCH:-0}"
DISABLE_CCACHE="${DISABLE_CCACHE:-0}"

resolve_ref() {
  local requested="$1"
  local pinned="$2"
  local branch="$3"
  case "$requested" in
    ""|pinned) echo "$pinned" ;;
    latest)    echo "$branch" ;;
    *)         echo "$requested" ;;
  esac
}

is_true() {
  case "${1,,}" in
    1|true|yes|on) return 0 ;;
    *)             return 1 ;;
  esac
}

fetch_repo() {
  local repo_url="$1"
  local target_ref="$2"
  local local_branch="$3"
  local dest_dir="$4"
  local shallow="${5:-1}"

  if [ ! -d "$dest_dir/.git" ]; then
    mkdir -p "$dest_dir"
    git -C "$dest_dir" init -q
    git -C "$dest_dir" remote add origin "$repo_url"
  else
    git -C "$dest_dir" remote set-url origin "$repo_url"
  fi

  if [ "$shallow" = "1" ]; then
    if ! git -C "$dest_dir" fetch --depth=1 --no-tags origin "$target_ref"; then
      echo "[WARN] Shallow fetch for ref '$target_ref' failed; falling back to branch '$local_branch' history..."
      git -C "$dest_dir" fetch --no-tags origin "$local_branch"
      git -C "$dest_dir" checkout -f -B "$local_branch" "$target_ref"
      return 0
    fi
  else
    # Full fetch (for small repos like SukiSU-Nova so Makefile git version/tags never need unshallow)
    if ! git -C "$dest_dir" fetch --tags origin "$target_ref"; then
      git -C "$dest_dir" fetch --tags origin "$local_branch"
      git -C "$dest_dir" checkout -f -B "$local_branch" "$target_ref"
      return 0
    fi
  fi

  git -C "$dest_dir" checkout -f -B "$local_branch" FETCH_HEAD
}

RESOLVED_KERNEL_REF="$(resolve_ref "$KERNEL_REF" "$KERNEL_COMMIT" "$KERNEL_BRANCH")"
RESOLVED_SUKISU_REF="$(resolve_ref "$SUKISU_REF" "$SUKISU_COMMIT" "$SUKISU_BRANCH")"
RESOLVED_AK3_REF="$(resolve_ref "$AK3_REF" "$AK3_COMMIT" "$AK3_BRANCH")"

mkdir -p "$WORK_DIR" "$REFS_DIR" "$TOOLS_DIR" "$DELIVER_DIR" "$(dirname "$SRC_DIR")"

# 1. Toolchain, external DTC (>= 1.5.0), & DTBO packaging tool
# (avoid accidentally picking host /usr/bin/clang on GHA)
CLANG_BIN_DIR=""
if [ -x "$TOOLS_DIR/clang/bin/clang" ]; then
  CLANG_BIN_DIR="$TOOLS_DIR/clang/bin"
elif [ -x "/opt/clang/bin/clang" ]; then
  CLANG_BIN_DIR="/opt/clang/bin"
else
  echo "=== Downloading Neutron Clang (${CLANG_RELEASE}) ==="
  mkdir -p "$TOOLS_DIR/clang"
  curl -fSL --retry 3 --retry-delay 5 "$CLANG_URL" -o "$WORK_DIR/clang.tar.zst"
  tar --zstd -xf "$WORK_DIR/clang.tar.zst" -C "$TOOLS_DIR/clang"
  rm -f "$WORK_DIR/clang.tar.zst"
  CLANG_BIN_DIR="$TOOLS_DIR/clang/bin"
fi
export PATH="$CLANG_BIN_DIR:$PATH"

# Require external dtc >= 1.5.0 (contains dgibson/dtc commit 0fcffda15e9f:
# "Merge nodes with local target label references").
# LineageOS/android_kernel_oneplus_sm8250's in-tree scripts/dtc is 1.4.6,
# which unconditionally emits separate orphan fragments for local &label
# references inside /plugin/ overlays — causing SM8250 ABL (libufdt) to hang.
DTC_EXT="${DTC_EXT:-$(command -v dtc || true)}"
if [ -z "$DTC_EXT" ] || [ ! -x "$DTC_EXT" ]; then
  echo "[ERROR] External dtc (>= 1.5.0) not found. Install device-tree-compiler or set DTC_EXT." >&2
  exit 1
fi
DTC_VERSION="$("$DTC_EXT" --version)"
python3 - "$DTC_VERSION" << 'PYEOF'
import re, sys
ver_str = sys.argv[1].strip()
m = re.search(r"DTC\s+(\d+)\.(\d+)\.(\d+)", ver_str)
if not m:
    raise SystemExit(f"[ERROR] Could not parse DTC version from: {ver_str!r}")
ver = tuple(int(x) for x in m.groups())
if ver < (1, 5, 0):
    raise SystemExit(
        f"[ERROR] External dtc {ver_str!r} is too old (< 1.5.0). "
        "dtc < 1.5.0 emits local-target fragments in /plugin/ overlays that hang SM8250 ABL."
    )
PYEOF

echo "=== Toolchain ==="
clang --version | head -n 2
ld.lld --version | head -n 1
echo "DTC_EXT=$DTC_EXT ($DTC_VERSION)"

MKDTBOIMG_BIN=""
if [ -x "$TOOLS_DIR/libufdt/mkdtboimg.py" ]; then
  MKDTBOIMG_BIN="$TOOLS_DIR/libufdt/mkdtboimg.py"
elif [ -x "/opt/tools/libufdt/mkdtboimg.py" ]; then
  MKDTBOIMG_BIN="/opt/tools/libufdt/mkdtboimg.py"
else
  echo "=== Downloading AOSP libufdt (mkdtboimg.py) ==="
  mkdir -p "$TOOLS_DIR/libufdt"
  curl -fsSL --retry 3 --retry-delay 5 "$LIBUFDT_URL" | tar -xz -C "$TOOLS_DIR/libufdt"
  chmod +x "$TOOLS_DIR/libufdt/"*.py
  MKDTBOIMG_BIN="$TOOLS_DIR/libufdt/mkdtboimg.py"
fi

# 2. Fetch upstream sources
if [ "$SKIP_FETCH" != "1" ] || [ ! -d "$SRC_DIR/.git" ]; then
  echo "=== Fetching Kernel ($KERNEL_REPO @ $RESOLVED_KERNEL_REF) ==="
  fetch_repo "$KERNEL_REPO" "$RESOLVED_KERNEL_REF" "$KERNEL_BRANCH" "$SRC_DIR" 1
fi

if [ "$SKIP_FETCH" != "1" ] || [ ! -d "$REFS_DIR/SukiSU-Nova/.git" ]; then
  echo "=== Fetching SukiSU-Nova ($SUKISU_REPO @ $RESOLVED_SUKISU_REF) ==="
  fetch_repo "$SUKISU_REPO" "$RESOLVED_SUKISU_REF" "$SUKISU_BRANCH" "$REFS_DIR/SukiSU-Nova" 0
fi

if [ "$SKIP_FETCH" != "1" ] || [ ! -d "$REFS_DIR/AnyKernel3/.git" ]; then
  echo "=== Fetching AnyKernel3 ($AK3_REPO @ $RESOLVED_AK3_REF) ==="
  fetch_repo "$AK3_REPO" "$RESOLVED_AK3_REF" "$AK3_BRANCH" "$REFS_DIR/AnyKernel3" 1
fi

KERNEL_SHA="$(git -C "$SRC_DIR" rev-parse HEAD)"
SUKISU_SHA="$(git -C "$REFS_DIR/SukiSU-Nova" rev-parse HEAD)"
AK3_SHA="$(git -C "$REFS_DIR/AnyKernel3" rev-parse HEAD)"

echo "=== Resolved Revisions ==="
echo "  Kernel:      $KERNEL_SHA"
echo "  SukiSU-Nova: $SUKISU_SHA"
echo "  AnyKernel3:  $AK3_SHA"

# 3. Clean tree, apply SUSFS v2.4.0 patch & integrate SukiSU-Nova
cd "$SRC_DIR"
if [ "$CLEAN_RESET" = "1" ]; then
  git checkout -f HEAD
  git clean -fdx -e KernelSU
fi

echo "=== Applying SUSFS v2.4.0 (Linux 4.19 backport) patch ==="
git apply --check "$PROJECT_DIR/patches/0001-susfs-v2.4.0-4.19.patch"
git apply "$PROJECT_DIR/patches/0001-susfs-v2.4.0-4.19.patch"

echo "=== Integrating SukiSU-Nova ($SUKISU_BRANCH) ==="
rm -rf KernelSU drivers/kernelsu
ln -s "$REFS_DIR/SukiSU-Nova" KernelSU
ln -s ../KernelSU/kernel drivers/kernelsu
grep -q "kernelsu" drivers/Makefile || printf "\nobj-\$(CONFIG_KSU) += kernelsu/\n" >> drivers/Makefile
grep -q 'source "drivers/kernelsu/Kconfig"' drivers/Kconfig || sed -i '/endmenu/i\source "drivers/kernelsu/Kconfig"' drivers/Kconfig

# Suppress '+' / '-dirty' suffix from scripts/setlocalversion
: > .scmversion

cp "$PROJECT_DIR/configs/custom.config" arch/arm64/configs/vendor/custom.config

# 4. Configure and compile
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-vanitas}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-instantnoodlep}"

CC_CMD="clang"
if [ "$DISABLE_CCACHE" != "1" ] && command -v ccache >/dev/null 2>&1; then
  CC_CMD="ccache clang"
fi

MAKE_ARGS=(
  -j"$(nproc)"
  O="$OUT_BUILD"
  ARCH=arm64
  LLVM=1
  LLVM_IAS=1
  CC="$CC_CMD"
  LD=ld.lld
  AR=llvm-ar
  NM=llvm-nm
  OBJCOPY=llvm-objcopy
  OBJDUMP=llvm-objdump
  STRIP=llvm-strip
  CROSS_COMPILE=aarch64-linux-gnu-
  CROSS_COMPILE_ARM32=arm-linux-gnueabi-
  DTC_EXT="$DTC_EXT"
  BRAND_SHOW_FLAG=oneplus
)

echo "=== Generating merged defconfig ==="
make "${MAKE_ARGS[@]}" vendor/kona-perf_defconfig vendor/oplus.config vendor/custom.config

# Apply safe optional overrides cleanly via Linux scripts/config
if [ -n "$KERNEL_LOCALVERSION" ]; then
  if [[ "$KERNEL_LOCALVERSION" =~ [\"\'\\[:space:]] ]]; then
    echo "[ERROR] Invalid KERNEL_LOCALVERSION value (contains whitespace or quotes): $KERNEL_LOCALVERSION" >&2
    exit 1
  fi
  "$SRC_DIR/scripts/config" --file "$OUT_BUILD/.config" --set-str CONFIG_LOCALVERSION "$KERNEL_LOCALVERSION"
fi

if is_true "$SUSFS_ENABLE_LOG"; then
  "$SRC_DIR/scripts/config" --file "$OUT_BUILD/.config" --enable CONFIG_KSU_SUSFS_ENABLE_LOG
else
  "$SRC_DIR/scripts/config" --file "$OUT_BUILD/.config" --disable CONFIG_KSU_SUSFS_ENABLE_LOG
fi

if is_true "$KSU_DEBUG"; then
  "$SRC_DIR/scripts/config" --file "$OUT_BUILD/.config" --enable CONFIG_KSU_DEBUG --disable CONFIG_KSU_NOPRINTK
else
  "$SRC_DIR/scripts/config" --file "$OUT_BUILD/.config" --disable CONFIG_KSU_DEBUG --enable CONFIG_KSU_NOPRINTK
fi

make "${MAKE_ARGS[@]}" olddefconfig

echo "=== Compiling Image and dtbs ==="
make "${MAKE_ARGS[@]}" Image dtbs

# 5. Run automated post-build verification gates
echo "=== Running post-build verification gates ==="
OUT_BUILD="$OUT_BUILD" \
KERNEL_LOCALVERSION="$KERNEL_LOCALVERSION" \
SUSFS_ENABLE_LOG="$SUSFS_ENABLE_LOG" \
KSU_DEBUG="$KSU_DEBUG" \
  bash "$PROJECT_DIR/scripts/verify.sh"

# 6. Export build metadata for release notes & step summaries
KREL="$(cat "$OUT_BUILD/include/config/kernel.release")"
CLANG_VER="$(clang --version | head -n 1)"
IMAGE_FILE_SIZE="$(stat -c%s "$OUT_BUILD/arch/arm64/boot/Image")"
IMAGE_HDR_SIZE="$(python3 -c 'import struct,sys; f=open(sys.argv[1],"rb"); f.seek(16); print(struct.unpack("<Q", f.read(8))[0])' "$OUT_BUILD/arch/arm64/boot/Image")"

cat > "$DELIVER_DIR/build-info.env" <<EOF
KERNEL_RELEASE=${KREL}
KERNEL_SHA=${KERNEL_SHA}
KERNEL_SHORT_SHA=${KERNEL_SHA:0:12}
KERNEL_REF_REQUESTED=${KERNEL_REF}
SUKISU_SHA=${SUKISU_SHA}
SUKISU_SHORT_SHA=${SUKISU_SHA:0:12}
SUKISU_REF_REQUESTED=${SUKISU_REF}
AK3_SHA=${AK3_SHA}
AK3_SHORT_SHA=${AK3_SHA:0:12}
CLANG_RELEASE=${CLANG_RELEASE}
CLANG_VERSION="${CLANG_VER}"
DTC_EXT=${DTC_EXT}
DTC_VERSION="${DTC_VERSION}"
KERNEL_LOCALVERSION=${KERNEL_LOCALVERSION}
BUILD_USER=${KBUILD_BUILD_USER}
BUILD_HOST=${KBUILD_BUILD_HOST}
SUSFS_ENABLE_LOG=${SUSFS_ENABLE_LOG}
KSU_DEBUG=${KSU_DEBUG}
IMAGE_FILE_SIZE=${IMAGE_FILE_SIZE}
IMAGE_HDR_SIZE=${IMAGE_HDR_SIZE}
EOF

# 7. Package ROM-agnostic deliverables
echo "=== Packaging AnyKernel3 zip, dtbo.img, kernel.config, and SHA256SUMS ==="
OUT_BUILD="$OUT_BUILD" \
REFS_DIR="$REFS_DIR" \
TOOLS_DIR="$TOOLS_DIR" \
MKDTBOIMG="$MKDTBOIMG_BIN" \
DELIVER_DIR="$DELIVER_DIR" \
  bash "$PROJECT_DIR/scripts/package.sh"
