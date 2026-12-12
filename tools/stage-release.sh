#!/usr/bin/env bash
# =============================================================================
# stage-release.sh - assemble the viogpu-custom release tree into OUTDIR with
# one SHA256SUMS. install.sh --from OUTDIR consumes exactly this layout.
# Used by .github/workflows/release.yml.
# =============================================================================
set -Eeuo pipefail

# --- CONFIG BLOCK ------------------------------------------------------------
SCRIPT_VERSION="0.1.0"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DRIVER_DIR="${DRIVER_DIR:-}"   # optional: dir holding viogpudo.sys/.inf/.cat
# -----------------------------------------------------------------------------

out="${1:?usage: stage-release.sh OUTDIR [DRIVER_DIR via env]}"
echo "[stage-release] version ${SCRIPT_VERSION}"
rm -rf "$out"; mkdir -p "$out"

cp "$HERE/install.sh" "$HERE/config.env" "$HERE/CONTRACT.md" "$HERE/README.md" "$HERE/NOTICE" "$out/"
cp -r "$HERE/patches" "$HERE/scripts" "$out/"

if [[ -n "$DRIVER_DIR" && -f "$DRIVER_DIR/viogpudo.sys" ]]; then
    mkdir -p "$out/driver"
    cp "$DRIVER_DIR"/viogpudo.sys "$DRIVER_DIR"/viogpudo.inf "$out/driver/"
    [[ -f "$DRIVER_DIR/viogpudo.cat" ]] && cp "$DRIVER_DIR/viogpudo.cat" "$out/driver/"
    echo "[stage-release] bundled signed driver"
else
    echo "[stage-release] driver NOT bundled (build it with EWDK, pass via DRIVER_DIR)"
fi

sed -n 's/^CONFIG_VERSION=//p' "$HERE/config.env" > "$out/CONFIG_VERSION"
( cd "$out" && find . -type f ! -name 'SHA256SUMS*' -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS.tmp && mv SHA256SUMS.tmp SHA256SUMS )
echo "[stage-release] staged $(find "$out" -type f | wc -l) files into $out"
