#!/usr/bin/env bash
# =============================================================================
# build-qemu.sh - fetch pinned QEMU, apply viogpu-custom patch, compile-check.
# Produces a qemu-system-x86_64 with the virtio-gpu PCI identity-override props.
# =============================================================================
set -Eeuo pipefail

# --- CONFIG BLOCK ------------------------------------------------------------
SCRIPT_VERSION="0.1.0"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$HERE/config.env}"
WORKDIR="${WORKDIR:-$HERE/.build/qemu}"
JOBS="${JOBS:-$(nproc)}"
# -----------------------------------------------------------------------------

echo "[build-qemu] version ${SCRIPT_VERSION}"
# shellcheck disable=SC1090
source "$CONFIG_FILE"
echo "[build-qemu] QEMU ref ${QEMU_REF}"

mkdir -p "$WORKDIR"; cd "$WORKDIR"
if [[ ! -d src/.git ]]; then
    git init -q src
    git -C src remote add origin "$QEMU_REPO" 2>/dev/null || true
fi
git -C src fetch --depth 1 origin "$QEMU_REF"
git -C src checkout -q -f FETCH_HEAD
git -C src clean -fdq

for p in "$HERE"/patches/qemu/*.patch; do
    echo "[build-qemu] apply $(basename "$p")"
    git -C src apply --check "$p"
    git -C src apply "$p"
done

cd src
./configure --target-list=x86_64-softmmu --disable-docs --disable-werror >/dev/null
make -j"$JOBS"
echo "[build-qemu] built: $(ls -1 build/qemu-system-x86_64 2>/dev/null || echo '(check build/ dir)')"
echo "[build-qemu] virtio-gpu-pci now accepts: x-pci-vendor-id, x-pci-device-id, x-pci-sub-vendor-id, x-pci-sub-device-id"
