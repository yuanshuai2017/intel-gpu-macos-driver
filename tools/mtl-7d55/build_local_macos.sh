#!/bin/sh
# Build (and optionally install) Meteor Lake (8086:7D55) IntelXe.kext + IntelXeFB.kext directly from git repo on macOS.
# Usage:
#   sh tools/mtl-7d55/build_local_macos.sh
#   sudo sh tools/mtl-7d55/build_local_macos.sh --install --efi /Volumes/1401/EFI

set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$REPO_ROOT/build/mtl-out"
DO_INSTALL=0
EFI_DIR=""

while [ $# -gt 0 ]; do
    case "$1" in
        --install)
            DO_INSTALL=1
            shift
            ;;
        --efi)
            [ $# -ge 2 ] || { echo "ERROR: --efi requires a path (e.g. /Volumes/1401/EFI)" >&2; exit 2; }
            EFI_DIR="$2"
            shift 2
            ;;
        --output)
            [ $# -ge 2 ] || { echo "ERROR: --output requires a directory" >&2; exit 2; }
            OUT_DIR="$2"
            shift 2
            ;;
        -h|--help)
            sed -n '2,6p' "$0"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

echo "================================================================"
echo " IntelXe MTL (8086:7D55) macOS Repo Build - $(date)"
echo "================================================================"
echo "Repo root : $REPO_ROOT"
echo "Output    : $OUT_DIR"

if [ "$DO_INSTALL" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: --install requires root privileges. Run with sudo:"
    echo "  sudo sh \"$0\" --install --efi \"${EFI_DIR:-/Volumes/1401/EFI}\""
    exit 1
fi

echo ""
echo "[1/5] Checking Apple Command Line Tools (clang++ / python3)..."
if ! xcode-select -p >/dev/null 2>&1; then
    echo "ERROR: Apple Command Line Tools is not installed."
    echo "Run WITHOUT sudo: xcode-select --install"
    exit 2
fi
CLANGXX="$(xcrun --find clang++ 2>/dev/null || true)"
PY3="$(xcrun --find python3 2>/dev/null || command -v python3 2>/dev/null || true)"
if [ -z "$CLANGXX" ] || [ ! -x "$CLANGXX" ] || [ -z "$PY3" ] || [ ! -x "$PY3" ]; then
    echo "ERROR: clang++ or python3 not found. Please run: xcode-select --install"
    exit 2
fi
echo "  Developer dir : $(xcode-select -p)"
echo "  python3       : $PY3 ($("$PY3" --version 2>&1))"

echo ""
echo "[2/5] Ensuring external/MacKernelSDK is present..."
SDK_DIR="$REPO_ROOT/external/MacKernelSDK"
if [ ! -f "$SDK_DIR/Library/x86_64/libkmod.a" ]; then
    mkdir -p "$REPO_ROOT/external"
    if command -v git >/dev/null 2>&1; then
        rm -rf "$SDK_DIR"
        git clone --depth 1 https://github.com/acidanthera/MacKernelSDK.git "$SDK_DIR"
    else
        echo "  git not found, downloading MacKernelSDK tarball..."
        curl -fsSL -o /tmp/MacKernelSDK.zip https://github.com/acidanthera/MacKernelSDK/archive/refs/heads/master.zip
        rm -rf "$SDK_DIR" /tmp/MacKernelSDK-extract
        mkdir -p /tmp/MacKernelSDK-extract
        ditto -x -k /tmp/MacKernelSDK.zip /tmp/MacKernelSDK-extract
        mv /tmp/MacKernelSDK-extract/MacKernelSDK-* "$SDK_DIR"
        rm -rf /tmp/MacKernelSDK.zip /tmp/MacKernelSDK-extract
    fi
fi
[ -f "$SDK_DIR/Library/x86_64/libkmod.a" ] || { echo "ERROR: MacKernelSDK setup failed"; exit 1; }
echo "  ok  $SDK_DIR"

echo ""
echo "[3/5] Ensuring pinned GuC/HuC firmware (linux-firmware 20261019)..."
(cd "$REPO_ROOT" && LINUX_FIRMWARE_REF=20261019 sh firmware/fetch.sh --probe lnl mtl)

echo ""
echo "[4/5] Compiling IntelXe.kext and IntelXeFB.kext..."
mkdir -p "$OUT_DIR"
(cd "$REPO_ROOT" && "$PY3" kernel/IntelXe/build.py --output "$OUT_DIR")

XE_BIN="$OUT_DIR/IntelXe.kext/Contents/MacOS/IntelXe"
FB_BIN="$OUT_DIR/IntelXeFB.kext/Contents/MacOS/IntelXeFB"
[ -s "$XE_BIN" ] || { echo "ERROR: IntelXe.kext missing"; exit 1; }
[ -s "$FB_BIN" ] || { echo "ERROR: IntelXeFB.kext missing"; exit 1; }
echo "  IntelXe.kext   : $(shasum -a 256 "$XE_BIN")"
echo "  IntelXeFB.kext : $(shasum -a 256 "$FB_BIN")"

if [ "$DO_INSTALL" -ne 1 ]; then
    echo ""
    echo "[5/5] Build finished (not installed)."
    echo "To install into EFI + /Library/Extensions + AuxKC, run:"
    echo "  sudo sh \"$0\" --install --efi /Volumes/1401/EFI"
    exit 0
fi

echo ""
echo "[5/5] Installing kexts, rebuilding AuxKC, and enabling intelxe_surfvram=2..."
csrutil status
if ! csrutil status | grep -qi "Kext Signing: disabled"; then
    echo "ERROR: Kext Signing is NOT disabled! Ensure csr-active-config = AwgAAA== and Reset NVRAM."
    exit 1
fi

if [ -z "$EFI_DIR" ]; then
    if [ -f /Volumes/1401/EFI/OC/config.plist ]; then
        EFI_DIR="/Volumes/1401/EFI"
    elif [ -f /Volumes/EFI/EFI/OC/config.plist ]; then
        EFI_DIR="/Volumes/EFI/EFI"
    else
        echo "ERROR: Could not auto-detect EFI directory. Pass --efi /Volumes/<NAME>/EFI"
        exit 1
    fi
fi

PLIST="$EFI_DIR/OC/config.plist"
EFI_KEXTS="$EFI_DIR/OC/Kexts"
[ -f "$PLIST" ] && [ -d "$EFI_KEXTS" ] || { echo "ERROR: Invalid EFI directory: $EFI_DIR"; exit 1; }

BAK_DIR="$REPO_ROOT/build/efi-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BAK_DIR"
[ -d "$EFI_KEXTS/IntelXe.kext" ] && ditto "$EFI_KEXTS/IntelXe.kext" "$BAK_DIR/IntelXe.kext"
cp "$PLIST" "$BAK_DIR/config.plist"
echo "  Backup saved to: $BAK_DIR"

rm -rf "$EFI_KEXTS/IntelXe.kext"
ditto "$OUT_DIR/IntelXe.kext" "$EFI_KEXTS/IntelXe.kext"
echo "  ok  Updated $EFI_KEXTS/IntelXe.kext"

rm -rf /Library/Extensions/IntelXeFB.kext
ditto "$OUT_DIR/IntelXeFB.kext" /Library/Extensions/IntelXeFB.kext
xattr -dr com.apple.quarantine /Library/Extensions/IntelXeFB.kext 2>/dev/null || true
chown -R root:wheel /Library/Extensions/IntelXeFB.kext
chmod -R 755 /Library/Extensions/IntelXeFB.kext
codesign -f -s - /Library/Extensions/IntelXeFB.kext
echo "  ok  Installed /Library/Extensions/IntelXeFB.kext"

KC="/Library/KernelCollections/AuxiliaryKernelExtensions.kc"
K="/System/Library/Kernels/kernel"
KMLOG="/tmp/auxkc_repo_build.log"
if [ -f "$K" ]; then
    kmutil create -n aux --volume-root / --allow-missing-kdk --kernel "$K" \
        -B /System/Library/KernelCollections/BootKernelExtensions.kc \
        -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
        --repository /Library/Extensions -A "${KC}.new" -z >"$KMLOG" 2>&1
else
    kmutil create -n aux --volume-root / --allow-missing-kdk \
        -B /System/Library/KernelCollections/BootKernelExtensions.kc \
        -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
        --repository /Library/Extensions -A "${KC}.new" -z >"$KMLOG" 2>&1
fi
if [ -s "${KC}.new" ]; then
    mv -f "${KC}.new" "$KC"
    echo "  ok  Rebuilt $KC ($(ls -lh "$KC" | awk '{print $5}'))"
else
    rm -f "${KC}.new"
    echo "  FAIL kmutil create failed:"
    cat "$KMLOG"
    exit 1
fi

"$PY3" - "$PLIST" <<'PYEOF'
import plistlib, sys
p = sys.argv[1]
with open(p, 'rb') as f:
    d = plistlib.load(f)
guid = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
nv = d['NVRAM']['Add'][guid]
tokens = nv.get('boot-args', '').split()
replaced = False
out = []
for t in tokens:
    if t.startswith('intelxe_surfvram='):
        out.append('intelxe_surfvram=2')
        replaced = True
    else:
        out.append(t)
if not replaced:
    out.append('intelxe_surfvram=2')
nv['boot-args'] = ' '.join(out)
with open(p, 'wb') as f:
    plistlib.dump(d, f, sort_keys=False)
print('  boot-args:', nv['boot-args'])
PYEOF

if ! plutil -lint "$PLIST"; then
    echo "ERROR: plutil -lint failed! Restoring config.plist backup..."
    cp "$BAK_DIR/config.plist" "$PLIST"
    exit 1
fi

/usr/sbin/nvram intelxe-guard=ok 2>/dev/null || true
/usr/sbin/nvram intelxe-accel-off=ok 2>/dev/null || true
sync
echo ""
echo "=== SUCCESS! Reboot macOS to activate the new MTL optimizations ==="