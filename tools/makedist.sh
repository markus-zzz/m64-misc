#!/usr/bin/env bash
# Build every core under fpga/cores/ and collect core.json + fpga.bin in dist/.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FPGA="$ROOT/fpga"
DIST="$ROOT/dist"

rm -rf "$DIST"
mkdir -p "$DIST/cores"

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

  if [[ ! -f "$FPGA/out/fpga.bin" ]]; then
    echo "ERROR: build of $core did not produce fpga/out/fpga.bin" >&2
    exit 1
  fi

  mkdir -p "$DIST/cores/$core"
  cp "$dir/core.json" "$DIST/cores/$core/core.json"
  cp "$FPGA/out/fpga.bin" "$DIST/cores/$core/fpga.bin"
done

rm -f "$ROOT/dist.zip"
(cd "$DIST" && zip -r "$ROOT/dist.zip" .)

echo "Done. Output in $DIST and $ROOT/dist.zip"
