#!/bin/sh
# Post-reboot verification report for Meteor Lake (8086:7D55) v2 optimizations
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
USB_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT="$USB_ROOT/mtl_v2_report.txt"
[ -w "$USB_ROOT" ] || OUT="/tmp/mtl_v2_report.txt"

{
echo "=== IntelXe MTL v2 Diagnostic Report - $(date) ==="
echo "macOS: $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion)) / $(uname -r)"
echo ""
echo "=== 1. SPDisplaysDataType ==="
system_profiler SPDisplaysDataType 2>&1
echo ""
echo "=== 2. boot-args & sysctl debug.intelxe ==="
nvram boot-args 2>&1 || true
echo ""
sysctl debug.intelxe 2>&1 || true
echo ""
echo "=== 3. Loaded Kexts (IntelXe / NMX) ==="
kmutil inspect -p /Library/KernelCollections/AuxiliaryKernelExtensions.kc 2>&1 | grep -iE "IntelXe|NMX" || true
ioreg -l -w0 -c IntelXe 2>&1 | grep -iE "IntelXe|model|device-id|Ready|Media|CCS|Surf" | head -n 40 || true
echo ""
echo "=== 4. IntelXe & IntelXeFB Kernel Log (boot / last 20m) ==="
log show --last 20m --predicate 'eventMessage CONTAINS[c] "IntelXe" OR eventMessage CONTAINS[c] "NVMTL"' --style compact 2>&1 | tail -n 160 || true
echo ""
echo "=== 5. VideoToolbox / Hardware Decode Check ==="
if [ -f /Library/GPUBundles/nvmtl/libmtl_preload.dylib ]; then
    echo "libmtl_preload.dylib present: /Library/GPUBundles/nvmtl/libmtl_preload.dylib"
fi
ls -la /Library/GPUBundles/nvmtl/ 2>&1 | head -n 30 || true
echo ""
echo "=== END REPORT ==="
} > "$OUT" 2>&1

sync
echo "Saved report to: $OUT"
tail -n 45 "$OUT"