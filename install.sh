#!/usr/bin/env bash
# install.sh - install/update/remove viogpu-custom on a Proxmox VE host.
#
# viogpu-custom is an INDEPENDENT host-tools add-on (shared CONTRACT.md):
#   - takes the shared lock /run/lock/pve-host-tools.lock;
#   - installs only its own files (/opt/viogpu-custom) and its own state
#     (/var/lib/viogpu-custom); writes only its own args.d fragment
#     70-viogpu-custom.args;
#   - NEVER touches pve-qemu, kvm.ko, the VM 'vga' key, packages, or any other
#     add-on's fragments. The virtio-gpu PCI identity-override properties come
#     from the realpc-built QEMU (realpc owns the QEMU layer); the QEMU patch is
#     shipped here only to be folded into that build, not applied to the host.
set -Eeuo pipefail

# ============================ CONFIG BLOCK ===================================
VERSION="0.1.0"
CONTRACT_VERSION=1
ROOT="${VIOGPU_INSTALL_ROOT:-}"                 # tests point this at a fake tree
PREFIX="$ROOT/opt/viogpu-custom"
LOCK="$ROOT/run/lock/pve-host-tools.lock"
STATE="$ROOT/var/lib/viogpu-custom/state"
ARGS_D="$ROOT/etc/pve-host-tools/args.d"
FRAGMENT_NAME="70-viogpu-custom.args"
REALPC_STATE="$ROOT${REALPC_DIR:-/root/realpc}/.realpc-state"
PIG_STATE="$ROOT/var/lib/pve-intel-gpu/state"
# PCI identity presented by the (realpc-patched) virtio-gpu device. Keep in sync
# with the driver/INF build (config.env) and the QEMU x-pci-* properties.
PCI_VENDOR_ID="${PCI_VENDOR_ID:-0x1AF5}"
PCI_DEVICE_ID="${PCI_DEVICE_ID:-0x1050}"
PCI_SUBSYS_VENDOR_ID="${PCI_SUBSYS_VENDOR_ID:-0x8086}"
PCI_SUBSYS_DEVICE_ID="${PCI_SUBSYS_DEVICE_ID:-0x2212}"
# =============================================================================

MODE=install; FROM=""; YES=0; FORCE=0; VMID=""

say()  { printf '[%s] %s\n' "$1" "$2" >&2; }
info() { say INFO "$*"; }; ok(){ say OK "$*"; }; warn(){ say WARN "$*"; }
die()  { say ERROR "$*"; exit 1; }

usage() {
    cat <<EOF
viogpu-custom install.sh v$VERSION

Usage: install.sh [--mode install|update|uninstall|check] [options]
  --from DIR     Install from a local checkout / downloaded release dir
  --vmid N       Also write the args.d fragment for VM N (attach the device)
  --yes          No confirmation prompt
  --force        uninstall: remove files even if the fragment is still present
  -h, --help     This help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --mode)  MODE="${2-}"; shift 2 || die "--mode needs a value" ;;
        --from)  FROM="${2-}"; shift 2 || die "--from needs a value" ;;
        --vmid)  VMID="${2-}"; shift 2 || die "--vmid needs a value" ;;
        --yes|-y) YES=1; shift ;;
        --force) FORCE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1 (see --help)" >&2; exit 2 ;;
    esac
done
case "$MODE" in install|update|uninstall|check) ;; *) die "Unknown mode: $MODE" ;; esac
[[ -z "$VMID" || "$VMID" =~ ^[0-9]+$ ]] || die "--vmid must be a number"

echo "[viogpu-custom] install.sh v$VERSION mode=$MODE" >&2

confirm() { [[ "$YES" == 1 ]] && return 0; [[ -t 0 ]] || die "Not interactive: add --yes"
    local a; read -r -p "$1 [y/N] " a; [[ "$a" == y || "$a" == Y || "$a" == yes ]]; }
need_root() { [[ -n "$ROOT" || "$(id -u)" == 0 ]] || die "Run as root"; }
kv() { [[ -f "$2" ]] && sed -n "s/^$1=//p" "$2" | tail -n1; return 0; }

take_lock() {
    command -v flock >/dev/null || die "flock is required"
    mkdir -p "$(dirname "$LOCK")"; exec {LOCK_FD}>"$LOCK"
    flock -w "${PIG_LOCK_TIMEOUT:-60}" "$LOCK_FD" \
        || die "Another host tool holds $LOCK (realpc / pve-intel-gpu running). Try again later."
}

contract_report() {
    local rp pig
    rp="$(kv CONTRACT_VERSION "$REALPC_STATE")"; pig="$(kv CONTRACT_VERSION "$PIG_STATE")"
    [[ -f "$REALPC_STATE" ]] && { [[ "$rp" == "$CONTRACT_VERSION" ]] && ok "realpc: host-tools contract v$rp matches" || warn "realpc contract v${rp:-?} vs ours v$CONTRACT_VERSION"; } || info "realpc: not installed"
    [[ -f "$PIG_STATE" ]] && { [[ "$pig" == "$CONTRACT_VERSION" ]] && ok "pve-intel-gpu: contract v$pig matches" || warn "pve-intel-gpu contract v${pig:-?} vs ours v$CONTRACT_VERSION"; } || info "pve-intel-gpu: not installed"
}

device_line() {   # the single QEMU argument line for our fragment
    printf -- "-device virtio-gpu-pci,id=viogpu-custom0,x-pci-vendor-id=%s,x-pci-device-id=%s,x-pci-sub-vendor-id=%s,x-pci-sub-device-id=%s\n" \
        "$PCI_VENDOR_ID" "$PCI_DEVICE_ID" "$PCI_SUBSYS_VENDOR_ID" "$PCI_SUBSYS_DEVICE_ID"
}

write_fragment() {   # idempotent: our fragment only
    [[ -n "$VMID" ]] || return 0
    local dir="$ARGS_D/$VMID"; mkdir -p "$dir"
    device_line > "$dir/$FRAGMENT_NAME"
    ok "Wrote $dir/$FRAGMENT_NAME (realpc assembles it into args: in filename order)"
    warn "virtio-gpu becomes the display only when 'vga' is none (realpc owns 'vga') - coordinate there."
}

stage_from_dir() {
    local d=$FROM; [[ -d "$d" ]] || die "No such directory: $d"
    [[ -f "$d/install.sh" ]] || die "$d is not a viogpu-custom release/checkout"
    mkdir -p "$STAGEDIR"
    cp -r "$d"/. "$STAGEDIR"/ 2>/dev/null || true
    if [[ -f "$d/SHA256SUMS" ]]; then (cd "$d" && sha256sum -c --quiet SHA256SUMS >&2) || die "Files do not match SHA256SUMS"; ok "SHA256SUMS verified"; fi
}

mode_install() {
    need_root; take_lock
    STAGEDIR="$(mktemp -d)"; trap 'rm -rf "$STAGEDIR"' EXIT
    [[ -n "$FROM" ]] || FROM="$(cd "$(dirname "$0")" && pwd)"
    stage_from_dir
    local drv=""; [[ -f "$STAGEDIR/driver/viogpudo.sys" ]] && drv="present" || drv="PENDING (build with EWDK)"
    info "viogpu-custom $VERSION  (driver: $drv)"
    contract_report
    confirm "Install viogpu-custom $VERSION to ${PREFIX#"$ROOT"}${VMID:+ and wire VM $VMID}?" || { info "Canceled"; exit 0; }
    mkdir -p "$PREFIX" "$(dirname "$STATE")"
    cp -r "$STAGEDIR"/. "$PREFIX"/ 2>/dev/null || true
    printf 'CONTRACT_VERSION=%s\nVERSION=%s\n' "$CONTRACT_VERSION" "$VERSION" > "$STATE"
    [[ -n "$VMID" ]] && { printf 'VMID=%s\n' "$VMID" >> "$STATE"; write_fragment; }
    ok "Installed viogpu-custom $VERSION: ${PREFIX#"$ROOT"}"
    [[ "$drv" != present ]] && warn "Signed driver not bundled yet - set EWDK_ISO_URL and re-run the driver workflow, then re-release."
    info "QEMU identity patch to fold into realpc: ${PREFIX#"$ROOT"}/patches/qemu/"
}

mode_uninstall() {
    need_root; [[ -d "$PREFIX" ]] || { info "Not installed"; return 0; }
    take_lock
    local frags; frags="$(find "$ARGS_D" -name "$FRAGMENT_NAME" 2>/dev/null | wc -l)"
    if [[ "$frags" -gt 0 && "$FORCE" != 1 ]]; then
        die "Our fragment is still wired to $frags VM(s). Remove with --vmid N first, or use --force."
    fi
    confirm "Remove ${PREFIX#"$ROOT"} and our args.d fragments?" || { info "Canceled"; exit 0; }
    find "$ARGS_D" -name "$FRAGMENT_NAME" -delete 2>/dev/null || true
    rm -rf "$PREFIX" "$(dirname "$STATE")"
    ok "viogpu-custom removed (other add-ons' fragments left untouched)"
}

mode_check() {
    if [[ -f "$STATE" ]]; then ok "Installed: viogpu-custom $(kv VERSION "$STATE")"
    else info "viogpu-custom not installed in ${PREFIX#"$ROOT"}"; fi
    local n; n="$(find "$ARGS_D" -name "$FRAGMENT_NAME" 2>/dev/null | wc -l)"
    info "Our args.d fragments wired: $n"
    contract_report
}

case "$MODE" in
    install|update) mode_install ;;
    uninstall)      mode_uninstall ;;
    check)          mode_check ;;
esac
