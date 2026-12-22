#!/usr/bin/env bash
set -euo pipefail

# Post-build verification gates for Vanitas Kernel (OnePlus 8 Pro / instantnoodlep)
# Checks:
#   1) ARM64 Image header magic, file size, and header image_size (< 64 MiB SM8250 ABL limit)
#   2) Effective .config assertions (SukiSU-Nova, SUSFS, LTO_NONE, Freezer, BBR, ZSTD, toggles)
#   3) Clean kernel.release string (no '+' or '-dirty' suffix)
#   4) Compile-time kallsyms hiding verification (0 leaked KSU/SUSFS symbols in release mode)

WORK_DIR="${WORK_DIR:-$HOME/vanitas-kernel-work}"
OUT_BUILD="${OUT_BUILD:-$WORK_DIR/out-build}"
KERNEL_LOCALVERSION="${KERNEL_LOCALVERSION:--Vanitas}"
SUSFS_ENABLE_LOG="${SUSFS_ENABLE_LOG:-false}"
KSU_DEBUG="${KSU_DEBUG:-false}"

IMAGE_BIN="$OUT_BUILD/arch/arm64/boot/Image"
CFG_FILE="$OUT_BUILD/.config"
KREL_FILE="$OUT_BUILD/include/config/kernel.release"
SYSMAP_FILE="$OUT_BUILD/System.map"
KALLSYMS_TOOL="$OUT_BUILD/scripts/kallsyms"

is_true() {
  case "${1,,}" in
    1|true|yes|on) return 0 ;;
    *)             return 1 ;;
  esac
}

require_cfg_y() {
  local sym="$1"
  if ! grep -qx "${sym}=y" "$CFG_FILE"; then
    echo "[FAIL] Expected ${sym}=y in $CFG_FILE" >&2
    exit 1
  fi
}

require_cfg_disabled() {
  local sym="$1"
  if grep -qx "${sym}=[ym]" "$CFG_FILE"; then
    echo "[FAIL] Expected ${sym} to be disabled in $CFG_FILE" >&2
    exit 1
  fi
}

echo "=== [Gate 1/4] Checking ARM64 Image magic & 64 MiB SM8250 ABL boundary ==="
if [ ! -f "$IMAGE_BIN" ]; then
  echo "[FAIL] Image not found at $IMAGE_BIN" >&2
  exit 1
fi

python3 - "$IMAGE_BIN" << 'PYEOF'
import os, struct, sys

path = sys.argv[1]
file_size = os.path.getsize(path)
limit = 64 * 1024 * 1024  # 64 MiB SM8250 ABL alignment boundary

with open(path, "rb") as f:
    hdr = f.read(64)

if len(hdr) < 64:
    raise SystemExit("[FAIL] Image is smaller than 64-byte ARM64 header")

magic = hdr[56:60]
text_offset, image_size = struct.unpack_from("<QQ", hdr, 8)

if magic != b"ARM\x64":
    raise SystemExit(f"[FAIL] Invalid ARM64 Image magic: {magic!r} (expected b'ARM\\x64')")

print(f"  File size:        {file_size:,} bytes ({file_size / (1024 * 1024):.2f} MiB)")
print(f"  Header image_size:{image_size:,} bytes ({image_size / (1024 * 1024):.2f} MiB)")
print(f"  SM8250 ABL limit: {limit:,} bytes (64.00 MiB)")

if file_size >= limit:
    raise SystemExit(f"[FAIL] Image file size {file_size} >= 64 MiB ABL limit!")
if image_size == 0 or image_size >= limit:
    raise SystemExit(f"[FAIL] ARM64 header image_size {image_size} out of safe range (0 < size < 64 MiB)!")

print("[PASS] ARM64 Image magic and 64 MiB SM8250 ABL boundary verified.")
PYEOF

echo "=== [Gate 2/4] Checking effective .config assertions ==="
if [ ! -f "$CFG_FILE" ]; then
  echo "[FAIL] .config not found at $CFG_FILE" >&2
  exit 1
fi

for sym in \
  CONFIG_KSU \
  CONFIG_KSU_HOSTSREDIRECT \
  CONFIG_KSU_SUSFS \
  CONFIG_KSU_SUSFS_INLINE_HOOK \
  CONFIG_KSU_SUSFS_SUS_PATH \
  CONFIG_KSU_SUSFS_SUS_MOUNT \
  CONFIG_KSU_SUSFS_SUS_KSTAT \
  CONFIG_KSU_SUSFS_SPOOF_UNAME \
  CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
  CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
  CONFIG_KSU_SUSFS_OPEN_REDIRECT \
  CONFIG_KSU_SUSFS_SUS_MAP \
  CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER \
  CONFIG_CGROUPS \
  CONFIG_CGROUP_FREEZER \
  CONFIG_FREEZER \
  CONFIG_OVERLAY_FS \
  CONFIG_TMPFS_XATTR \
  CONFIG_CRYPTO_ZSTD \
  CONFIG_TCP_CONG_BBR \
  CONFIG_DEFAULT_BBR \
  CONFIG_LTO_NONE
do
  require_cfg_y "$sym"
done

for sym in \
  CONFIG_LTO_CLANG \
  CONFIG_THINLTO \
  CONFIG_CFI_CLANG \
  CONFIG_SHADOW_CALL_STACK \
  CONFIG_KFENCE \
  CONFIG_LOCALVERSION_AUTO
do
  require_cfg_disabled "$sym"
done

if ! grep -qx "CONFIG_LOCALVERSION=\"${KERNEL_LOCALVERSION}\"" "$CFG_FILE"; then
  echo "[FAIL] Expected CONFIG_LOCALVERSION=\"${KERNEL_LOCALVERSION}\" in $CFG_FILE" >&2
  exit 1
fi

if is_true "$SUSFS_ENABLE_LOG"; then
  require_cfg_y CONFIG_KSU_SUSFS_ENABLE_LOG
else
  require_cfg_disabled CONFIG_KSU_SUSFS_ENABLE_LOG
fi

if is_true "$KSU_DEBUG"; then
  require_cfg_y CONFIG_KSU_DEBUG
  require_cfg_disabled CONFIG_KSU_NOPRINTK
else
  require_cfg_disabled CONFIG_KSU_DEBUG
  require_cfg_y CONFIG_KSU_NOPRINTK
fi

echo "[PASS] All required .config assertions passed."

echo "=== [Gate 3/4] Checking clean kernel.release string ==="
KREL="$(cat "$KREL_FILE")"
echo "  kernel.release: $KREL"
if [[ "$KREL" == *"+"* ]] || [[ "$KREL" == *"-dirty"* ]]; then
  echo "[FAIL] kernel.release contains '+' or '-dirty': $KREL" >&2
  exit 1
fi
if [ -n "$KERNEL_LOCALVERSION" ]; then
  if [[ "$KREL" != *"$KERNEL_LOCALVERSION" ]]; then
    echo "[FAIL] kernel.release does not end with '${KERNEL_LOCALVERSION}': $KREL" >&2
    exit 1
  fi
  if [[ "$KREL" == *"${KERNEL_LOCALVERSION}${KERNEL_LOCALVERSION}" ]]; then
    echo "[FAIL] kernel.release has duplicated localversion '${KERNEL_LOCALVERSION}': $KREL" >&2
    exit 1
  fi
fi
echo "[PASS] Clean kernel.release verified."

echo "=== [Gate 4/4] Checking compile-time kallsyms symbol hiding ==="
STRICT_HIDE=1
if is_true "$KSU_DEBUG" || is_true "$SUSFS_ENABLE_LOG"; then
  STRICT_HIDE=0
fi

if [ ! -x "$KALLSYMS_TOOL" ] || [ ! -f "$SYSMAP_FILE" ]; then
  echo "[FAIL] Missing $KALLSYMS_TOOL or $SYSMAP_FILE for kallsyms verification" >&2
  exit 1
fi

python3 - "$KALLSYMS_TOOL" "$SYSMAP_FILE" "$STRICT_HIDE" << 'PYEOF'
import codecs, re, subprocess, sys

kallsyms_tool, sysmap_path, strict_flag = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
pattern = re.compile(r"(susfs|kernelsu|sukisu|^ksu_)", re.IGNORECASE)

raw_hits = []
with open(sysmap_path, "r", encoding="utf-8", errors="ignore") as f:
    sysmap_data = f.read()
for line in sysmap_data.splitlines():
    parts = line.split()
    if len(parts) >= 3 and pattern.search(parts[2]):
        raw_hits.append(parts[2])

proc = subprocess.run(
    [kallsyms_tool, "--all-symbols", "--ksu-susfs-symbol-hide"],
    input=sysmap_data.encode("utf-8"),
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    check=True,
)
asm = proc.stdout.decode("utf-8", errors="replace")

# Parse kallsyms_token_table (.asciz "...") and kallsyms_names (.byte ...)
tokens = []
name_entries = []
section = None

asciz_re = re.compile(r'\.asciz\s+"((?:\\.|[^"\\])*)"')
byte_re = re.compile(r'\.byte\s+(.+)')

for line in asm.splitlines():
    s = line.strip()
    if s.startswith("kallsyms_names:"):
        section = "names"
        continue
    if s.startswith("kallsyms_token_table:"):
        section = "tokens"
        continue
    if s.startswith("kallsyms_") and s.endswith(":"):
        section = None
        continue

    if section == "tokens":
        m = asciz_re.search(s)
        if m:
            tokens.append(codecs.decode(m.group(1), "unicode_escape"))
    elif section == "names":
        m = byte_re.search(s)
        if m:
            vals = [int(tok.strip(), 0) for tok in m.group(1).split(",") if tok.strip()]
            if vals:
                name_entries.append(vals)

if len(tokens) != 256:
    raise SystemExit(f"[FAIL] Expected 256 kallsyms tokens, parsed {len(tokens)}")
if len(name_entries) < 10000:
    raise SystemExit(f"[FAIL] Unexpectedly small kallsyms table: {len(name_entries)} entries")

# Decode length-prefixed token byte stream
flat = [b for row in name_entries for b in row]
idx = 0
decoded_count = 0
leaked = []
while idx < len(flat):
    length = flat[idx]
    idx += 1
    if length == 0:
        break
    if idx + length > len(flat):
        raise SystemExit("[FAIL] Truncated kallsyms_names stream")
    sym_full = "".join(tokens[b] for b in flat[idx:idx + length])
    idx += length
    decoded_count += 1
    sym_name = sym_full[1:] if len(sym_full) > 1 else sym_full
    if pattern.search(sym_name):
        leaked.append(sym_name)

print(f"  Raw System.map KSU/SUSFS symbols: {len(raw_hits)}")
print(f"  Decoded kallsyms total entries:   {decoded_count}")
print(f"  Exposed KSU/SUSFS symbols:        {len(leaked)}")

if leaked:
    preview = ", ".join(leaked[:15])
    if strict_flag:
        raise SystemExit(f"[FAIL] Found {len(leaked)} exposed KSU/SUSFS symbols in kallsyms: {preview}")
    else:
        print(f"[WARN] Debug mode active; {len(leaked)} KSU/SUSFS symbols exposed: {preview}")
else:
    print(f"[PASS] Compile-time kallsyms hiding verified ({len(raw_hits)} -> 0 exposed symbols).")
PYEOF
