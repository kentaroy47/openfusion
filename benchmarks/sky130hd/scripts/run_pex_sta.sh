#!/usr/bin/env bash
# =============================================================================
# run_pex_sta.sh — 100% Pure-OSS SKY130HD OpenRCX PEX + Multi-Corner OpenSTA
#                  (Base OpenSTA & OpenFusion-STA Miller SI alpha=0.85/0.70)
#                  across TT 1.80V 25C, SS 1.40V -40C, and FF 1.95V -40C
# =============================================================================
set -euo pipefail

DESIGN="${1:?usage: run_pex_sta.sh <ibex|cv32e40p> <label> <routed_odb> <out_dir>}"
LABEL="${2:?}"
ODB_FILE="${3:?}"
OUT_DIR="${4:?}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$BENCH_ROOT/../.." && pwd)"
PEX_TCL="$REPO_ROOT/openfusion/sta_pex/of_pex_sta.tcl"
OPENROAD_BIN="${OPENROAD_BIN:-openroad}"
PYTHON_BIN="${PYTHON_BIN:-python3}"

if [[ "$DESIGN" == "ibex" ]]; then
  SDC_FILE="$BENCH_ROOT/constraints/ibex_sky130.sdc"
elif [[ "$DESIGN" == "cv32e40p" ]]; then
  SDC_FILE="$BENCH_ROOT/constraints/cv32e40p_sky130.sdc"
else
  echo "ERROR: unknown design '$DESIGN'"
  exit 1
fi

mkdir -p "$OUT_DIR"
SPEF_FILE="$OUT_DIR/openrcx_sky130hd.spef"

echo "=== [PEX+STA] ${DESIGN}/${LABEL}: [1/4] OpenRCX 2.5D Coupled Extraction ==="
BENCH_ROOT="$BENCH_ROOT" ODB_FILE="$ODB_FILE" SDC_FILE="$SDC_FILE" \
  OUT_DIR="$OUT_DIR" CORNER="rcx_only" SPEF_FILE="$SPEF_FILE" PYTHON_BIN="$PYTHON_BIN" \
  "$OPENROAD_BIN" -no_init -exit "$PEX_TCL" \
  > "$OUT_DIR/rcx_extract.log" 2>&1
grep -E "OF_PHYS_SUMMARY|OF_OPENRCX_DONE" "$OUT_DIR/rcx_extract.log" || true

for corner in tt ss ff; do
  echo "=== [PEX+STA] ${DESIGN}/${LABEL}: Corner=${corner} (Base + Miller SI) ==="
  BENCH_ROOT="$BENCH_ROOT" ODB_FILE="$ODB_FILE" SDC_FILE="$SDC_FILE" \
    OUT_DIR="$OUT_DIR" CORNER="$corner" SPEF_FILE="$SPEF_FILE" \
    ALPHA_SETUP=0.85 ALPHA_HOLD=0.70 PYTHON_BIN="$PYTHON_BIN" \
    "$OPENROAD_BIN" -no_init -exit "$PEX_TCL" \
    > "$OUT_DIR/pex_sta_${corner}.log" 2>&1
  grep -E "OF_SI_MILLER_SUMMARY|OF_PEX_STA|OF_PHYS_SUMMARY" "$OUT_DIR/pex_sta_${corner}.log" || true
done

echo "=== [PEX+STA] ${DESIGN}/${LABEL}: TT Base Power Summary ==="
cat "$OUT_DIR/of_sta_tt_base_power.rpt" || true
echo "PEX_STA_DONE ${DESIGN} ${LABEL}"
