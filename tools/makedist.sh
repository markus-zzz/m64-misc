#!/usr/bin/env bash
# Build every core under fpga/cores/ plus the system files (BIOS, font) and
# collect everything in dist/ and dist.zip.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FPGA="$ROOT/fpga"
DIST="$ROOT/dist"

die() {
  echo "ERROR: $*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command '$1' not found in PATH"
}

require_file() {
  [[ -f "$1" ]] || die "expected file not found: $1"
}

on_error() {
  echo "ERROR: $(basename "$0") failed at line $1 (exit code $2)" >&2
}
trap 'on_error "$LINENO" "$?"' ERR

for cmd in vivado make python3 zip; do
  require_cmd "$cmd"
done

rm -rf "$DIST"
mkdir -p "$DIST/cores" "$DIST/system"

# --- Cores ---------------------------------------------------------------
for dir in "$FPGA"/cores/*/; do
  core="$(basename "$dir")"

  if [[ ! -f "$dir/core_top.sv" ]]; then
    echo "Skipping $core: no core_top.sv"
    continue
  fi
  if [[ ! -f "$dir/core.json" ]]; then
    echo "Skipping $core: no core.json"
    continue
  fi

  echo "=== Building $core ==="
  rm -f "$FPGA/out/fpga.bin"
  (cd "$FPGA" && vivado -mode batch -source flow.tcl -tclargs "$core")
  [[ -f "$FPGA/out/fpga.bin" ]] || die "build of $core did not produce fpga/out/fpga.bin"

  mkdir -p "$DIST/cores/$core"
  cp "$dir/core.json" "$DIST/cores/$core/core.json"
  cp "$FPGA/out/fpga.bin" "$DIST/cores/$core/fpga.bin"
done

# --- System BIOS ---------------------------------------------------------
echo "=== Building system BIOS ==="
make -C "$FPGA/fw" clean
make -C "$FPGA/fw"
require_file "$FPGA/fw/bios.bin"
cp "$FPGA/fw/bios.bin" "$DIST/system/"

# --- System font ---------------------------------------------------------
echo "=== Generating system font ==="
python3 "$ROOT/tools/gen_font.py" --bin "$DIST/system/font16x16.bin"
require_file "$DIST/system/font16x16.bin"

# --- Package -------------------------------------------------------------
rm -f "$ROOT/dist.zip"
(cd "$DIST" && zip -r "$ROOT/dist.zip" .)

echo "Done. Output in $DIST and $ROOT/dist.zip"
