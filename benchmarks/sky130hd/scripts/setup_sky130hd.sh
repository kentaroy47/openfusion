#!/usr/bin/env bash
# =============================================================================
# setup_sky130hd.sh — Prepare Apache-2.0 SKY130HD PDK Views & Verify RTL
#   Usage:
#     bash benchmarks/sky130hd/scripts/setup_sky130hd.sh
#   Optional env vars:
#     OPENROAD_SRC=/path/to/OpenROAD   (copy SKY130HD views locally instead of curl)
#     SKY130_FORMAL_PDK=/path/to/formal_pdk.v  (optional, only for check_equiv.sh Link C)
# =============================================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PDK_DIR="$BENCH_ROOT/pdk/sky130hd"
RTL_DIR="$BENCH_ROOT/rtl"
mkdir -p "$PDK_DIR" "$RTL_DIR"

SKY_FILES=(
  sky130hd.tlef
  sky130_fd_sc_hd_merged.lef
  sky130_fd_sc_hd__tt_025C_1v80.lib
  sky130_fd_sc_hd__ss_n40C_1v40.lib
  sky130_fd_sc_hd__ff_n40C_1v95.lib
  sky130hd.tracks
  sky130hd.rc
  sky130hd.pdn.tcl
  sky130hd.rcx_rules
  sky130hd.vars
)

if [[ -n "${OPENROAD_SRC:-}" && -d "$OPENROAD_SRC/test/sky130hd" ]]; then
  echo "=== Copying Apache-2.0 SKY130HD views from OPENROAD_SRC=$OPENROAD_SRC ==="
  for f in "${SKY_FILES[@]}"; do
    cp -f "$OPENROAD_SRC/test/sky130hd/$f" "$PDK_DIR/$f"
  done
else
  BASE_URL="https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD/08f67ee5ecd14db5a42be8c610bbfd1ccf079299/test/sky130hd"
  echo "=== Fetching pinned Apache-2.0 SKY130HD views from OpenROAD (commit 08f67ee5ecd) ==="
  for f in "${SKY_FILES[@]}"; do
    if [[ ! -s "$PDK_DIR/$f" ]]; then
      echo "  Downloading $f..."
      curl -fsSL "$BASE_URL/$f" -o "$PDK_DIR/$f"
    fi
  done
fi

# Optional functional Verilog model for Yosys formal equivalence Link C (check_equiv.sh)
if [[ -n "${SKY130_FORMAL_PDK:-}" && -f "$SKY130_FORMAL_PDK" ]]; then
  cp -f "$SKY130_FORMAL_PDK" "$PDK_DIR/formal_pdk.v"
elif [[ ! -s "$PDK_DIR/formal_pdk.v" ]]; then
  FORMAL_URL="https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/master/flow/platforms/sky130hd/verilog/sky130_fd_sc_hd.v"
  echo "=== Fetching optional SKY130HD functional Verilog model (formal_pdk.v) ==="
  if ! curl -fsSL "$FORMAL_URL" -o "$PDK_DIR/formal_pdk.v"; then
    echo "  NOTE: Could not download formal_pdk.v (only required for scripts/check_equiv.sh Link C)."
    rm -f "$PDK_DIR/formal_pdk.v"
  fi
fi

echo "=== Verifying vendored benchmark RTL wrappers ==="
for v in ibex_bench_top_sv2v.v cv32e40p_bench_top_sv2v.v; do
  if [[ -s "$RTL_DIR/$v" ]]; then
    echo "  OK: $RTL_DIR/$v ($(wc -l < "$RTL_DIR/$v") lines)"
  else
    echo "  MISSING: $RTL_DIR/$v (see benchmarks/sky130hd/rtl/README.md)"
    exit 1
  fi
done
echo "SETUP_SKY130HD_DONE"
