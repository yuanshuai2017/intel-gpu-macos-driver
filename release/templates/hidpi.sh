#!/bin/bash
# SPDX-License-Identifier: MIT
# hidpi.sh: Universal one-key HiDPI configurator ("Larger Text ... More Space" Apple Retina tiles
# in System Settings > Displays) for IntelXeFB (Arc B580/B570/Pro BMG & Lunar Lake Arc 130V/140V).
#
# Supports BOTH built-in panels (Head 0, IntelXeFramebuffer) and external Type-C / DP / HDMI monitors
# (Head 1+, IntelXeFramebufferPipe), automatically reading each head's real IOFBScalerInfo limits,
# native resolution, physical width (target-default-ppmm), and patching CTA-861 HDMI-TV / YCbCr EDIDs
# into clean RGB-only EDIDs (preserving high-refresh-rate DTDs) so macOS unlocks all 2x Retina modes.
#
# Usage:
#   ./hidpi.sh                         Show human-readable HiDPI status for all displays (read-only)
#   ./hidpi.sh --status                Machine-readable key=value status (IntelXe Manager compatible)
#   sudo ./hidpi.sh --on [options]     Enable HiDPI on all connected displays (or targeted head)
#   sudo ./hidpi.sh --off [options]    Remove IntelXeHiDPI overrides and disable HiDPI
#   sudo ./hidpi.sh --menu             Interactive one-key-hidpi menu (CN/EN)
#
# Options for --on / --off:
#   --head <all|internal|external|0|1> Target specific display (default: all)
#   --custom "W1xH1,W2xH2,..."         Custom HiDPI "looks like" sizes (e.g. "1920x1080,1600x900")
#   --force                            Back up and replace a pre-existing third-party override
#   --no-edid-patch                    Do not strip CTA-861 HDMI-TV/YCbCr extension from EDID
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH

OVR=/Library/Displays/Contents/Resources/Overrides
WS=/Library/Preferences/com.apple.windowserver
BK="/Library/Application Support/intel-gpu-macos-driver"
MARK=IntelXeHiDPI
LEGACY_MARK=IntelXeExternalHiDPI

fb_supports() {
    grep -qa "intelxefb-hidpi" /Library/Extensions/IntelXeFB.kext/Contents/MacOS/IntelXeFB 2>/dev/null
}

ovr_path() { printf '%s/DisplayVendorID-%x/DisplayProductID-%x' "$OVR" "$1" "$2"; }

is_our_override() {
    local f="$1"
    [ -f "$f" ] || return 1
    /usr/libexec/PlistBuddy -c "Print :$MARK" "$f" >/dev/null 2>&1 || \
    /usr/libexec/PlistBuddy -c "Print :$LEGACY_MARK" "$f" >/dev/null 2>&1
}

# Enumerate all connected IntelXe displays (fallback to IODisplayConnect if IntelXeFB not active).
# Prints TSV lines:
#   head_idx  kind(internal|external)  vid  pid  native_w  native_h  max_w  max_h  phys_mm  scaler_on  cta_tv  max_pclk_khz  name
enumerate_displays() {
    local fb_dump id_dump
    fb_dump=$(ioreg -lw0 -r -c IOFramebuffer -d 5 2>/dev/null || true)
    id_dump=$(ioreg -lw0 -r -c IODisplayConnect -d 2 2>/dev/null || true)
    FB_DUMP="$fb_dump" ID_DUMP="$id_dump" python3 - <<'PYEOF'
import os, re, struct, sys

fb_text = os.environ.get("FB_DUMP", "")
id_text = os.environ.get("ID_DUMP", "")

# Split top-level IOFramebuffer blocks starting with "+-o <Name>  <class <Cls>"
blocks = re.split(r'(?m)(?=^\+-o\s+)', fb_text)
displays = []

def parse_edid_meta(eb):
    phys_mm = 0
    name = ""
    cta_tv = 0
    if not eb or len(eb) < 128:
        return phys_mm, name, cta_tv
    if eb[21] > 0:
        phys_mm = eb[21] * 10
    for off in (54, 72, 90, 108):
        if off + 18 <= len(eb) and eb[off] == 0 and eb[off+1] == 0 and eb[off+3] == 0xFC:
            name = eb[off+5:off+18].split(b"\n")[0].decode("ascii", "ignore").strip()
            break
    if len(eb) >= 256 and eb[126] >= 1 and eb[128] == 0x02:
        cta = eb[128:256]
        dtd_off = max(4, min(127, cta[2]))
        if (cta[3] & 0xF0) != 0 or b"\x03\x0c\x00" in cta[4:dtd_off]:
            cta_tv = 1
    return phys_mm, name, cta_tv

for blk in blocks:
    m_hdr = re.match(r'^\+-o\s+(\S+)\s+<class\s+(\S+),', blk)
    if not m_hdr:
        continue
    cls = m_hdr.group(2)
    if cls not in ("IntelXeFramebuffer", "IntelXeFramebufferPipe"):
        continue
    # Skip disconnected secondary pipe
    m_conn = re.search(r'"IntelXeFBConnected"\s*=\s*(Yes|No)', blk)
    if cls == "IntelXeFramebufferPipe" and m_conn and m_conn.group(1) == "No":
        continue
    m_idx = re.search(r'"IOFBDependentIndex"\s*=\s*(\d+)', blk)
    head_idx = int(m_idx.group(1)) if m_idx else (1 if cls == "IntelXeFramebufferPipe" else 0)

    # Extract child AppleDisplay / AppleBacklightDisplay info
    m_vid = re.search(r'"DisplayVendorID"\s*=\s*(\d+)', blk)
    m_pid = re.search(r'"DisplayProductID"\s*=\s*(\d+)', blk)
    if not m_vid or not m_pid:
        continue
    vid = int(m_vid.group(1))
    pid = int(m_pid.group(1))

    # Native width/height: prefer IntelXeFBModes (Head 0), fallback to NVRMTiming
    nw = nh = 0
    m_modes = re.search(r'"IntelXeFBModes"\s*=\s*"(\d+)x(\d+)', blk)
    if m_modes:
        nw, nh = int(m_modes.group(1)), int(m_modes.group(2))
    else:
        m_tm = re.search(r'"NVRMTiming"\s*=\s*<([0-9a-fA-F]+)>', blk)
        if m_tm and len(m_tm.group(1)) >= 64:
            tb = bytes.fromhex(m_tm.group(1))
            nw = int.from_bytes(tb[8:12], "little")
            nh = int.from_bytes(tb[24:28], "little")
    if not nw or not nh:
        continue

    # Scaler limits from IOFBScalerInfo (bytes 20..24 = maxW, 24..28 = maxH)
    scaler_on = 0
    max_w = 5120 if cls == "IntelXeFramebufferPipe" else 4096
    max_h = 2880 if cls == "IntelXeFramebufferPipe" else 2400
    m_sc = re.search(r'"IOFBScalerInfo"\s*=\s*<([0-9a-fA-F]+)>', blk)
    if m_sc and len(m_sc.group(1)) >= 56:
        sb = bytes.fromhex(m_sc.group(1))
        sw = int.from_bytes(sb[20:24], "little")
        sh = int.from_bytes(sb[24:28], "little")
        if sw >= 1024 and sh >= 768:
            max_w, max_h = sw, sh
            scaler_on = 1

    # Link max pixel clock from IOFBTimingRange (bytes 40..48 = maxPixelClock Hz)
    max_pclk_khz = 540000
    m_tr = re.search(r'"IOFBTimingRange"\s*=\s*<([0-9a-fA-F]+)>', blk)
    if m_tr and len(m_tr.group(1)) >= 96:
        trb = bytes.fromhex(m_tr.group(1))
        pclk_hz = struct.unpack("<Q", trb[40:48])[0]
        if pclk_hz >= 100000000:
            max_pclk_khz = pclk_hz // 1000

    # Prefer IODisplayEDIDOriginal (raw hardware EDID when override active), else IODisplayEDID
    m_ed_orig = re.search(r'"IODisplayEDIDOriginal"\s*=\s*<([0-9a-fA-F]+)>', blk)
    m_ed = re.search(r'"IODisplayEDID"\s*=\s*<([0-9a-fA-F]+)>', blk)
    ed_hex = m_ed_orig.group(1) if m_ed_orig else (m_ed.group(1) if m_ed else "")
    eb = bytes.fromhex(ed_hex) if ed_hex else b""
    phys_mm, ed_name, cta_tv = parse_edid_meta(eb)

    # Determine internal vs external
    is_internal = (
        cls == "IntelXeFramebuffer"
        and (
            "AppleBacklightDisplay" in blk
            or re.search(r'"IntelXeFBEdidAux"\s*=\s*"A"', blk) is not None
            or (phys_mm > 0 and phys_mm <= 380)
        )
    )
    kind = "internal" if is_internal else "external"
    if not phys_mm:
        phys_mm = 300 if is_internal else 600
    if is_internal:
        name = "Color LCD"
    else:
        name = ed_name if ed_name else f"External Display ({nw}x{nh})"

    displays.append((head_idx, kind, vid, pid, nw, nh, max_w, max_h, phys_mm, scaler_on, cta_tv, max_pclk_khz, name))

# Fallback for generic / pre-IntelXeFramebufferPipe environments
if not displays and id_text:
    vids = re.findall(r'"DisplayVendorID"\s*=\s*(\d+)', id_text)
    pids = re.findall(r'"DisplayProductID"\s*=\s*(\d+)', id_text)
    if vids and pids:
        displays.append((0, "external", int(vids[-1]), int(pids[-1]), 2560, 1440, 4096, 2304, 600, 0, 0, 540000, "Display"))

displays.sort(key=lambda x: x[0])
for d in displays:
    print("\t".join(str(x) for x in d))
PYEOF
}

# Build a Display Override plist for a single display using python3 (handles scale-resolutions,
# target-default-ppmm, and idempotent CTA-861 HDMI-TV -> RGB-only IODisplayEDID patching).
build_override_plist() {
    local head_idx="$1" kind="$2" vid="$3" pid="$4" nw="$5" nh="$6" max_w="$7" max_h="$8" phys_mm="$9"
    local max_pclk_khz="${10}" name="${11}" custom_sizes="${12}" no_edid_patch="${13}" existing_ovr="${14}" out_file="${15}"
    local fb_dump
    fb_dump=$(ioreg -lw0 -r -c IOFramebuffer -d 5 2>/dev/null || true)

    FB_DUMP="$fb_dump" python3 - "$head_idx" "$kind" "$vid" "$pid" "$nw" "$nh" "$max_w" "$max_h" "$phys_mm" \
        "$max_pclk_khz" "$name" "$custom_sizes" "$no_edid_patch" "$existing_ovr" "$out_file" <<'PYEOF'
import os, plistlib, re, struct, sys

(head_idx, kind, vid, pid, nw, nh, max_w, max_h, phys_mm, max_pclk_khz,
 name, custom_sizes, no_edid_patch, existing_ovr, out_file) = sys.argv[1:]
head_idx = int(head_idx); vid = int(vid); pid = int(pid)
nw = int(nw); nh = int(nh); max_w = int(max_w); max_h = int(max_h)
phys_mm = max(100, int(phys_mm)); max_pclk_khz = int(max_pclk_khz)
no_edid_patch = (no_edid_patch == "1")

def select_looks():
    if custom_sizes:
        out = []
        for tok in re.split(r'[,\s]+', custom_sizes.strip()):
            m = re.match(r'^(\d+)[xX](\d+)$', tok)
            if not m:
                continue
            lw, lh = int(m.group(1)) & ~1, int(m.group(2)) & ~1
            if lw >= 640 and lh >= 400 and 2 * lw <= max_w and 2 * lh <= max_h:
                if (lw, lh) not in out:
                    out.append((lw, lh))
        if not out:
            sys.stderr.write(f"ERROR: no custom sizes fit within scaler max {max_w}x{max_h}\n")
            sys.exit(1)
        return out, out[len(out) // 2][0]

    looks = []
    # 16:10 panels (e.g. 2880x1800, 2560x1600, 1920x1200)
    if abs(nw * 10 - nh * 16) <= 32:
        cands = [(2048, 1280), (1920, 1200), (1800, 1124), (1680, 1050), (1440, 900), (1280, 800), (1024, 640)]
        max_lw = nw if nw < 2560 else nw - 1
        for lw, lh in cands:
            if 1024 <= lw <= max_lw and lh >= 640 and 2 * lw <= max_w and 2 * lh <= max_h:
                looks.append((lw, lh))
        if kind == "internal" and nw >= 2560:
            def_lw = (nw // 2) & ~1
        elif nw >= 2560:
            def_lw = 1680 if 2 * 1680 <= max_w else ((nw // 2) & ~1)
        else:
            def_lw = nw if 2 * nw <= max_w else 1440
    # 16:9 panels (5K 5120x2880, 4K 3840x2160, QHD 2560x1440, FHD 1920x1080)
    elif abs(nw * 9 - nh * 16) <= 32:
        if nw < 2560:
            # 1080p / FHD panels: MPDisplay::bucketizeDisplayModes uses step = 1080/6 = 180px down to
            # minHeight = 640px. Choosing 1920x1080 -> 1706x960 -> 1440x810 -> 1152x648 (plus 1280x720
            # in "Show all resolutions") avoids the 1080->900->720->540(<640) 3-bucket trap, guaranteeing
            # >=4 pure 2x HiDPI buckets across all 13"-32" 1080p screens so _hqModesForChiclets=1 and
            # DisplaysExt unlocks Apple's native "Larger Text ... More Space" Retina chiclet UI!
            cands = [(1920, 1080), (1706, 960), (1440, 810), (1280, 720), (1152, 648)]
            for lw, lh in cands:
                if lw <= nw and lh >= 640 and 2 * lw <= max_w and 2 * lh <= max_h:
                    looks.append((lw, lh))
            def_lw = nw if (2 * nw <= max_w and 2 * nh <= max_h) else 1706
        else:
            cands = [(2560, 1440), (2304, 1296), (2048, 1152), (1920, 1080), (1706, 960),
                     (1600, 900), (1440, 810), (1280, 720)]
            max_lw = 2048 if nw == 2560 else nw - 1
            for lw, lh in cands:
                if 1280 <= lw <= max_lw and 2 * lw <= max_w and 2 * lh <= max_h and lw < nw:
                    looks.append((lw, lh))
            def_lw = 1920
    # 21:9 ultrawide (3840x1600, 3440x1440, 2560x1080) and generic ratios (3:2 3000x2000 / 2160x1440, 4:3, etc.)
    else:
        top_lw = min((nw - 2) if nw >= 2560 else nw, max_w // 2)
        top_lh = int(round(top_lw * nh / float(nw))) & ~1
        if 2 * top_lh > max_h:
            top_lh = (max_h // 2) & ~1
            top_lw = int(round(top_lh * nw / float(nh))) & ~1
        min_lh = 648 if nh >= 1080 else 480
        # Spread 5-6 even steps from top_lh down to min_lh so bucketizeDisplayModes finds >=4 2x buckets
        for frac in (1.00, 0.89, 0.78, 0.67, 0.56, 0.50):
            lh = int(round(min_lh + (top_lh - min_lh) * (frac - 0.50) / 0.50)) & ~1
            if lh < min_lh:
                lh = min_lh
            lw = int(round(lh * nw / float(nh))) & ~1
            if lw >= 640 and lh >= 400 and 2 * lw <= max_w and 2 * lh <= max_h and (lw, lh) not in looks:
                looks.append((lw, lh))
        # Ensure exact 1/2 native Retina mode (nw/2 x nh/2) is included when >= 640px tall
        half_w, half_h = (nw // 2) & ~1, (nh // 2) & ~1
        if half_h >= 640 and 2 * half_w <= max_w and 2 * half_h <= max_h:
            if (half_w, half_h) not in looks:
                looks.append((half_w, half_h))
        looks.sort(key=lambda p: -p[0])
        if (nw * 10 > nh * 22) and nw >= 3000 and len(looks) >= 2:
            # 21:9 3440x1440 / 3840x1600: default at ~2300w (2x >= 3840) so 4K-style chiclet bucketing
            # keeps native 1x + 3-4 crisp 2x HiDPI tiles instead of letting 1x backing modes sneak in.
            def_lw = looks[1][0]
        elif half_h >= 640 and 2 * half_w <= max_w and 2 * half_h <= max_h:
            def_lw = half_w
        else:
            def_lw = looks[min(1, len(looks) - 1)][0] if looks else (nw // 2)

    # Fallback if native is very small or unusual
    if not looks:
        for num, den in ((3, 4), (2, 3), (1, 2)):
            lw = (nw * num // den) & ~1
            lh = (nh * num // den) & ~1
            if lw >= 640 and lh >= 400 and 2 * lw <= max_w and 2 * lh <= max_h:
                looks.append((lw, lh))
        def_lw = looks[0][0] if looks else (nw // 2)
    return looks, def_lw

looks, def_lw = select_looks()
# Compute target-default-ppmm so System Settings unlocks standard Apple Retina visual tiles
ppmm = round((2.0 * def_lw) / float(phys_mm), 7)
if kind == "internal" and nw == 2880 and nh == 1800:
    ppmm = 10.0699301

# Extract raw EDID for this head to check for CTA-861 HDMI-TV/YCbCr flags
patched_edid = None
edid_status = "clean"
if not no_edid_patch:
    fb_text = os.environ.get("FB_DUMP", "")
    raw_edid = None
    for blk in re.split(r'(?m)(?=^\+-o\s+)', fb_text):
        m_v = re.search(r'"DisplayVendorID"\s*=\s*(\d+)', blk)
        m_p = re.search(r'"DisplayProductID"\s*=\s*(\d+)', blk)
        if not m_v or not m_p or int(m_v.group(1)) != vid or int(m_p.group(1)) != pid:
            continue
        m_orig = re.search(r'"IODisplayEDIDOriginal"\s*=\s*<([0-9a-fA-F]+)>', blk)
        m_cur = re.search(r'"IODisplayEDID"\s*=\s*<([0-9a-fA-F]+)>', blk)
        if m_orig:
            raw_edid = bytes.fromhex(m_orig.group(1))
        elif m_cur:
            raw_edid = bytes.fromhex(m_cur.group(1))
        break

    if raw_edid and len(raw_edid) >= 256 and raw_edid[126] >= 1 and raw_edid[128] == 0x02:
        cta = raw_edid[128:256]
        dtd_off = max(4, min(127, cta[2]))
        if (cta[3] & 0xF0) != 0 or b"\x03\x0c\x00" in cta[4:dtd_off]:
            base = bytearray(raw_edid[:128])
            base[24] &= ~0x18  # RGB 4:4:4 only (strip YCbCr 4:4:4 / 4:2:2 bits)
            p0 = base[54] | (base[55] << 8)
            w0 = base[56] | ((base[58] & 0xF0) << 4)
            h0 = base[59] | ((base[61] & 0xF0) << 4)
            best_dtd = None
            best_pclk = p0 * 10
            pos = cta[2]
            while pos >= 4 and pos + 18 <= 127:
                d = cta[pos:pos+18]
                p = d[0] | (d[1] << 8)
                if p == 0:
                    break
                ha = d[2] | ((d[4] & 0xF0) << 4)
                va = d[5] | ((d[7] & 0xF0) << 4)
                if ha == w0 and va == h0 and best_pclk < p * 10 <= max_pclk_khz:
                    best_pclk = p * 10
                    best_dtd = d
                pos += 18
            if best_dtd is not None:
                # Rescue highest link-valid refresh-rate DTD into dummy/serial/string slot
                slot = None
                for tag in (0x10, 0xFF, 0xFE):
                    for off in (72, 90, 108):
                        if base[off] == 0 and base[off+1] == 0 and base[off+3] == tag:
                            slot = off
                            break
                    if slot is not None:
                        break
                if slot is not None:
                    base[slot:slot+18] = best_dtd
            base[126] = 0
            base[127] = (256 - (sum(base[:127]) & 0xFF)) & 0xFF
            assert (sum(base) & 0xFF) == 0
            patched_edid = bytes(base)
            edid_status = "patched"
    elif existing_ovr and os.path.isfile(existing_ovr):
        # Idempotency: if a prior IntelXeHiDPI override already patched IODisplayEDID and macOS
        # is currently serving the patched 128-byte EDID without IODisplayEDIDOriginal, preserve it.
        try:
            with open(existing_ovr, "rb") as fp:
                prev = plistlib.load(fp)
            if (prev.get("IntelXeHiDPI") or prev.get("IntelXeExternalHiDPI")) and isinstance(prev.get("IODisplayEDID"), bytes):
                patched_edid = prev["IODisplayEDID"]
                edid_status = "preserved"
        except Exception:
            pass

# Build Apple Retina scale-resolutions entries (matching Apple's MacBook Pro Retina / Pro Display XDR
# overrides): emit both 2x backing sizes (8B + 12B 0x1 + 16B 0x1/0x200000 + 16B 0x9/0xA00000) and their
# paired 1x logical sizes (8B + 12B 0x1). CoreDisplay requires the 8B/12B/16B(1,0x200000) backing entries
# to instantiate 2*lw x 2*lh modes in IOFBModes on 1080p panels where 2*lw > native.
def pack_words(*words):
    return struct.pack(">" + "I" * len(words), *words)

scale_entries = []
seen = set()
def add_entry(blob):
    if blob not in seen:
        seen.add(blob)
        scale_entries.append(blob)

for lw, lh in looks:
    bw, bh = 2 * lw, 2 * lh
    # 2x HiDPI backing
    add_entry(pack_words(bw, bh, 9, 0x00A00000))
    add_entry(pack_words(bw, bh, 1, 0x00200000))
    add_entry(pack_words(bw, bh, 1))
    add_entry(pack_words(bw, bh))
    # Paired 1x logical size
    if lw <= nw and lh <= nh:
        add_entry(pack_words(lw, lh, 1))
        add_entry(pack_words(lw, lh))

plist = {
    "DisplayProductName": name,
    "DisplayVendorID": vid,
    "DisplayProductID": pid,
    "IOGFlags": 4,
    "IntelXeHiDPI": True,
    "target-default-ppmm": float(ppmm),
    "scale-resolutions": scale_entries,
}
if patched_edid is not None:
    plist["IODisplayEDID"] = patched_edid
    plist["IntelXeHiDPIEdidPatched"] = True

with open(out_file, "wb") as fp:
    plistlib.dump(plist, fp, fmt=plistlib.FMT_XML)

sizes_str = " ".join(f"{lw}x{lh}" for lw, lh in looks)
print(f"{edid_status}|{ppmm}|{sizes_str}")
PYEOF
}

status() {
    local nv ws boot_hidpi lines count=0
    nv=$(nvram intelxefb-hidpi 2>/dev/null | cut -f2 || true); [ "$nv" = 1 ] || nv=0
    boot_hidpi=0
    sysctl -n kern.bootargs 2>/dev/null | grep -qw "intelxefb_hidpi=1" && boot_hidpi=1 || true
    ws=$(defaults read "$WS" DisplayResolutionEnabled 2>/dev/null || echo 0)
    lines=$(enumerate_displays || true)

    # Head 0 summary (100% compatible with IntelXe Manager / app/Sources/Display.swift)
    local p_vid="" p_pid="" p_native="" p_ovr="none" p_active=0
    local extra=()
    while IFS=$'\t' read -r hidx kind vid pid nw nh maxw maxh pmm scon ctatv pclk name; do
        [ -n "${vid:-}" ] || continue
        local f ovr="none" edp="0"
        f=$(ovr_path "$vid" "$pid")
        if [ -f "$f" ]; then
            if is_our_override "$f"; then
                ovr="ours"
                /usr/libexec/PlistBuddy -c "Print :IODisplayEDID" "$f" >/dev/null 2>&1 && edp="1"
            else
                ovr="other"
            fi
        fi
        if [ "$count" -eq 0 ]; then
            p_vid="$vid"; p_pid="$pid"; p_native="${nw}x${nh}"; p_ovr="$ovr"; p_active="$scon"
        fi
        extra+=("display_${count}=head${hidx}|${kind}|$(printf '%04x:%04x' "$vid" "$pid")|${nw}x${nh}|scaler=${maxw}x${maxh}(${scon})|cta_tv=${ctatv}|edid_patched=${edp}|override=${ovr}|${name}")
        count=$((count + 1))
    done <<< "$lines"

    echo "hidpi_supported=$(fb_supports && echo 1 || echo 0)"
    echo "hidpi_nvram=$nv"
    echo "hidpi_bootarg=$boot_hidpi"
    echo "hidpi_override=$p_ovr"
    echo "hidpi_windowserver=$ws"
    echo "hidpi_active=$p_active"
    echo "display=${p_vid:+$(printf '%04x:%04x' "$p_vid" "$p_pid")}"
    echo "native=$p_native"
    echo "display_count=$count"
    local e
    for e in "${extra[@]+"${extra[@]}"}"; do echo "$e"; done
}

human() {
    local s; s=$(status)
    get() { sed -n "s/^$1=//p" <<<"$s"; }
    echo "============================================================"
    echo "  IntelXe One-Key HiDPI Status (Built-in + External)"
    echo "============================================================"
    echo "  IntelXeFB HiDPI support     $( [ "$(get hidpi_supported)" = 1 ] && echo yes || echo 'no: install IntelXeFB 0.1.3+ first')"
    echo "  NVRAM intelxefb-hidpi       $(get hidpi_nvram) (boot-arg: $(get hidpi_bootarg))"
    echo "  DisplayResolutionEnabled    $(get hidpi_windowserver)"
    echo "  Connected displays          $(get display_count)"
    local n; n=$(get display_count)
    local i=0
    while [ "$i" -lt "${n:-0}" ]; do
        local row; row=$(get "display_${i}")
        IFS='|' read -r hd kind id nat sc tv ep ov nm <<<"$row"
        echo "  ----------------------------------------------------------"
        echo "  [$i] $nm ($hd, $kind)"
        echo "      Vendor:Product   $id"
        echo "      Native / Scaler  $nat  ($sc)"
        echo "      EDID CTA-TV      $( [ "$tv" = "cta_tv=1" ] && echo 'YES (needs RGB-only EDID patch)' || echo 'no (RGB clean)' )  [$ep]"
        echo "      Override         ${ov#override=}"
        i=$((i + 1))
    done
    echo "============================================================"
}

match_target() {
    local target="$1" hidx="$2" kind="$3"
    case "$target" in
        all|"")   return 0 ;;
        internal) [ "$kind" = "internal" ] ;;
        external) [ "$kind" = "external" ] ;;
        0|1|2|3)  [ "$hidx" = "$target" ] ;;
        *)        return 1 ;;
    esac
}

on() {
    local target="${1:-all}" custom="${2:-}" force="${3:-0}" no_edid="${4:-0}"
    [ "$(id -u)" = 0 ] || { echo "--on needs root: sudo $0 --on"; exit 1; }
    fb_supports || { echo "IntelXeFB does not support HiDPI modes yet: install IntelXeFB 0.1.3+ first"; exit 1; }
    local lines; lines=$(enumerate_displays || true)
    [ -n "$lines" ] || { echo "ERROR: no connected displays found"; exit 1; }

    local applied=0 skipped=0
    mkdir -p "$BK/backups"
    while IFS=$'\t' read -r hidx kind vid pid nw nh maxw maxh pmm scon ctatv pclk name; do
        [ -n "${vid:-}" ] || continue
        match_target "$target" "$hidx" "$kind" || continue
        local f tmp res ed_st ppmm_out sizes_out
        f=$(ovr_path "$vid" "$pid")
        if [ -f "$f" ] && ! is_our_override "$f"; then
            if [ "$force" = 1 ]; then
                local bak="$BK/backups/DisplayVendorID-$(printf '%x' "$vid")-ProductID-$(printf '%x' "$pid")-$(date +%Y%m%d-%H%M%S).bak"
                cp -p "$f" "$bak"
                echo "  bak   $f -> $bak"
            else
                echo "  skip  $f exists and was not written by hidpi.sh (pass --force to back up & replace)"
                skipped=$((skipped + 1))
                continue
            fi
        fi
        tmp=$(mktemp -t hidpi)
        res=$(build_override_plist "$hidx" "$kind" "$vid" "$pid" "$nw" "$nh" "$maxw" "$maxh" "$pmm" "$pclk" "$name" "$custom" "$no_edid" "$f" "$tmp")
        plutil -lint "$tmp" >/dev/null
        mkdir -p "$(dirname "$f")"
        install -o root -g wheel -m 644 "$tmp" "$f"
        rm -f "$tmp"
        IFS='|' read -r ed_st ppmm_out sizes_out <<<"$res"
        echo "  ok    [head $hidx / $kind] $name ($(printf '%04x:%04x' "$vid" "$pid"), ${nw}x${nh})"
        echo "        file: $f"
        echo "        HiDPI looks-like: $sizes_out (ppmm=$ppmm_out, EDID=$ed_st)"
        applied=$((applied + 1))
    done <<< "$lines"

    if [ "$applied" -eq 0 ]; then
        [ "$skipped" -gt 0 ] && exit 1
        echo "ERROR: no display matched target '$target'"
        exit 1
    fi

    if [ ! -f "$BK/hidpi-ws-was-set" ]; then
        defaults read "$WS" DisplayResolutionEnabled >/dev/null 2>&1 && echo 1 > "$BK/hidpi-ws-was-set" || echo 0 > "$BK/hidpi-ws-was-set"
    fi
    defaults write "$WS" DisplayResolutionEnabled -bool YES
    echo "  ok    DisplayResolutionEnabled=YES"
    nvram intelxefb-hidpi=1
    echo "  ok    NVRAM intelxefb-hidpi=1"
    echo "== Restart macOS to apply; then choose your Retina scale in System Settings > Displays."
}

off() {
    local target="${1:-all}"
    [ "$(id -u)" = 0 ] || { echo "--off needs root: sudo $0 --off"; exit 1; }
    local lines; lines=$(enumerate_displays || true)
    local removed=0
    while IFS=$'\t' read -r hidx kind vid pid nw nh maxw maxh pmm scon ctatv pclk name; do
        [ -n "${vid:-}" ] || continue
        match_target "$target" "$hidx" "$kind" || continue
        local f; f=$(ovr_path "$vid" "$pid")
        if [ -f "$f" ] && is_our_override "$f"; then
            rm -f "$f"
            echo "  ok    removed $f ($name)"
            removed=$((removed + 1))
        elif [ -f "$f" ]; then
            echo "  keep  $f (not written by hidpi.sh)"
        fi
    done <<< "$lines"

    # When disabling all, also clean any orphaned IntelXeHiDPI overrides from unplugged monitors
    if [ "$target" = "all" ] && [ -d "$OVR" ]; then
        local f
        while IFS= read -r f; do
            [ -n "$f" ] || continue
            if is_our_override "$f"; then
                rm -f "$f"
                echo "  ok    removed offline override $f"
                removed=$((removed + 1))
            fi
        done < <(find "$OVR" -maxdepth 2 -type f -name 'DisplayProductID-*' 2>/dev/null || true)

        if [ -f "$BK/hidpi-ws-was-set" ]; then
            [ "$(cat "$BK/hidpi-ws-was-set")" = 1 ] || { defaults delete "$WS" DisplayResolutionEnabled 2>/dev/null || true; echo "  ok    DisplayResolutionEnabled removed"; }
            rm -f "$BK/hidpi-ws-was-set"
        fi
        nvram intelxefb-hidpi=0
        echo "  ok    NVRAM intelxefb-hidpi=0"
    fi
    echo "== Removed $removed override(s). Restart macOS to apply."
}

menu() {
    [ "$(id -u)" = 0 ] || { echo "Interactive menu needs root: sudo $0 --menu"; exit 1; }
    human
    echo ""
    echo "请选择操作 / Choose an action:"
    echo "  (1) 一键开启全部已连接屏幕的 Retina HiDPI（推荐 / 自动修复外接屏 HDMI-TV EDID）"
    echo "  (2) 仅开启内屏 HiDPI (internal / head 0)"
    echo "  (3) 仅开启外接屏 HiDPI (external / head 1)"
    echo "  (4) 自定义 HiDPI 逻辑分辨率 (例如 1920x1080,1600x900,1440x810)"
    echo "  (5) 关闭并清理全部 HiDPI Override（还原默认）"
    echo "  (0) 退出 / Exit"
    printf "\n输入编号 [0-5]: "
    local choice=""
    read -r choice || exit 0
    case "$choice" in
        1) on all "" 1 0 ;;
        2) on internal "" 1 0 ;;
        3) on external "" 1 0 ;;
        4)
            printf "选择目标屏幕 [all / internal / external / 0 / 1] (默认 all): "
            local tgt=""; read -r tgt || true; [ -n "$tgt" ] || tgt="all"
            printf "输入逻辑分辨率列表，逗号分隔 (如 1920x1080,1600x900,1440x810): "
            local cust=""; read -r cust || true
            [ -n "$cust" ] || { echo "未输入分辨率，已取消"; exit 1; }
            on "$tgt" "$cust" 1 0
            ;;
        5) off all ;;
        0) exit 0 ;;
        *) echo "无效选项: $choice"; exit 1 ;;
    esac
}

CMD=""
TARGET="all"
CUSTOM=""
FORCE=0
NO_EDID=0

while [ $# -gt 0 ]; do
    case "$1" in
        --status|--on|--off|--menu|-i) CMD="$1"; shift ;;
        --head)       TARGET="${2:?--head requires an argument}"; shift 2 ;;
        --internal)   TARGET="internal"; shift ;;
        --external)   TARGET="external"; shift ;;
        --custom)     CUSTOM="${2:?--custom requires WxH,...}"; shift 2 ;;
        --force)      FORCE=1; shift ;;
        --no-edid-patch) NO_EDID=1; shift ;;
        -h|--help)    sed -n '3,22p' "$0"; exit 0 ;;
        *)            echo "Unknown option: $1"; sed -n '10,22p' "$0"; exit 2 ;;
    esac
done

case "$CMD" in
    "")         human ;;
    --status)   status ;;
    --on)       on "$TARGET" "$CUSTOM" "$FORCE" "$NO_EDID" ;;
    --off)      off "$TARGET" ;;
    --menu|-i)  menu ;;
esac
