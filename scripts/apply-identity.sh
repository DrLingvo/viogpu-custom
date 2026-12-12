#!/usr/bin/env bash
# =============================================================================
# apply-identity.sh - inject config.env identity into a fetched virtio-win tree.
# Run AFTER patches/viogpu/*.patch is applied. Idempotent.
#
# Usage: scripts/apply-identity.sh <path-to-virtio-win-source-root>
# =============================================================================
set -Eeuo pipefail

# --- CONFIG BLOCK ------------------------------------------------------------
SCRIPT_VERSION="0.1.0"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$HERE/config.env}"
# -----------------------------------------------------------------------------

echo "[apply-identity] version ${SCRIPT_VERSION}"

[[ -f "$CONFIG_FILE" ]] || { echo "ERROR: config not found: $CONFIG_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
source "$CONFIG_FILE"

SRC="${1:?usage: apply-identity.sh <virtio-win-source-root>}"
[[ -d "$SRC/viogpu/viogpudo" ]] || { echo "ERROR: not a virtio-win tree: $SRC" >&2; exit 1; }

echo "[apply-identity] VEN=${PCI_VENDOR_ID} DEV=${PCI_DEVICE_ID} name='${ADAPTER_NAME}'"

SRC="$SRC" \
PCI_VENDOR_ID="$PCI_VENDOR_ID" PCI_DEVICE_ID="$PCI_DEVICE_ID" \
ADAPTER_NAME="$ADAPTER_NAME" ADAPTER_VENDOR="$ADAPTER_VENDOR" \
python3 - <<'PY'
import os, re
src=os.environ["SRC"]
ven=int(os.environ["PCI_VENDOR_ID"],16); dev=int(os.environ["PCI_DEVICE_ID"],16)
ven4=f"{ven:04X}"; dev4=f"{dev:04X}"
name=os.environ["ADAPTER_NAME"]; vendor=os.environ["ADAPTER_VENDOR"]
old_hwid="VEN_1AF4&DEV_1050"; new_hwid=f"VEN_{ven4}&DEV_{dev4}"

def patch(path, fn, required=False):
    p=os.path.join(src,path); s=open(p,encoding="utf-8").read(); s2=fn(s)
    if s2==s:
        print("  identity: unchanged", path)
        if required: raise SystemExit(f"anchor missing in {path}")
        return
    open(p,"w",encoding="utf-8").write(s2); print("  identity:",path)

def inf(s):
    s=s.replace(old_hwid,new_hwid)
    s=re.sub(r'(?m)^VioGpuDod\.DeviceDesc\s*=.*$', f'VioGpuDod.DeviceDesc = "{name}"', s)
    s=re.sub(r'(?m)^VENDOR\s*=.*$', f'VENDOR = "{vendor}"', s)
    return s
patch("viogpu/viogpudo/viogpudo.inx", inf)

# viogpu_pci.h fallbacks -> config values
def ph(s):
    s=re.sub(r'(?m)^#define VIOGPU_CUSTOM_VENDOR_ID .*$',
             f'#define VIOGPU_CUSTOM_VENDOR_ID 0x{ven4}', s)
    s=re.sub(r'(?m)^#define VIOGPU_CUSTOM_DEVICE_ID .*$',
             f'#define VIOGPU_CUSTOM_DEVICE_ID 0x{dev4}', s)
    return s
patch("viogpu/common/viogpu_pci.h", ph)

# user-mode helper hardcoded hardware id (on-disk bytes contain "PCI\\VEN_1AF4&DEV_1050")
def app(s):
    return s.replace("PCI\\\\"+old_hwid, "PCI\\\\"+new_hwid)
app_path="viogpu/viogpuap/GpuAdaptersMgr.cpp"
if os.path.exists(os.path.join(src,app_path)):
    patch(app_path, app)
PY

echo "[apply-identity] done."
