#!/usr/bin/env bash
# =============================================================================
# run_pnr.sh — Launch SKY130HD PnR Leg (stock vs openfusion) + OpenRCX PEX STA
#   Usage:
#     run_pnr.sh <ibex|cv32e40p> <stock|openfusion> [die_w] [die_h] [netlist_v] [pin_tcl] [write_pins]
#
#   When die_w/die_h/netlist_v/pin_tcl are omitted, deterministic defaults are
#   used (550x550 um for Ibex, 980x980 um for CV32E40P) with shared I/O pins
#   exported by the stock run and reused by the openfusion run.
# =============================================================================
set -euo pipefail

DESIGN="${1:?usage: run_pnr.sh <ibex|cv32e40p> <stock|openfusion> [die_w] [die_h] [netlist_v] [pin_tcl] [write_pins]}"
MODE="${2:?}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$BENCH_ROOT/../.." && pwd)"
OPENROAD_BIN="${OPENROAD_BIN:-openroad}"
PYTHON_BIN="${PYTHON_BIN:-python3}"

run_timed() {
  local time_file="$1"; shift
  if [[ -x /usr/bin/time ]] && /usr/bin/time -v true >/dev/null 2>&1; then
    /usr/bin/time -v -o "$time_file" "$@"
  else
    local t0 t1
    t0=$(date +%s)
    "$@"
    t1=$(date +%s)
    printf "Elapsed (wall clock) time (m:ss): %d:%02d\n" $(( (t1 - t0) / 60 )) $(( (t1 - t0) % 60 )) > "$time_file"
  fi
}

if [[ "$DESIGN" == "ibex" ]]; then
  TOP="ibex_bench_top"
  SDC_FILE="$BENCH_ROOT/constraints/ibex_sky130.sdc"
  DEFAULT_W=550
  DEFAULT_H=550
elif [[ "$DESIGN" == "cv32e40p" ]]; then
  TOP="cv32e40p_bench_top"
  SDC_FILE="$BENCH_ROOT/constraints/cv32e40p_sky130.sdc"
  DEFAULT_W=980
  DEFAULT_H=980
else
  echo "ERROR: unknown design '$DESIGN'"
  exit 1
fi

DIE_W="${3:-$DEFAULT_W}"
DIE_H="${4:-$DEFAULT_H}"
NETLIST_V="${5:-$BENCH_ROOT/work/synth/${DESIGN}_${MODE}/${TOP}.net.v}"
SHARED_PINS="$BENCH_ROOT/work/pnr/${DESIGN}_shared_pins.tcl"
PIN_TCL="${6:-}"
WRITE_PINS="${7:-}"

if [[ -z "$PIN_TCL" && -z "$WRITE_PINS" ]]; then
  if [[ -f "$SHARED_PINS" ]]; then
    PIN_TCL="$SHARED_PINS"
  else
    WRITE_PINS="$SHARED_PINS"
  fi
fi

if [[ ! -f "$NETLIST_V" ]]; then
  echo "ERROR: Synthesized netlist not found: $NETLIST_V"
  echo "       Run synthesis first (e.g., make synth-${DESIGN/e40p/})."
  exit 1
fi

OUT_DIR="$BENCH_ROOT/work/pnr/${DESIGN}_${MODE}"
mkdir -p "$OUT_DIR"

# Strictly unset ALL OpenFusion C++ env vars first so Stock leg is 100% Stock OpenROAD 26Q2
unset OF_GPL_ICG_WEIGHT OF_GPL_ICG_EPS_UM OF_GPL_ICG_DEADZONE_UM OF_GPL_ICG_SUBSTR
unset OF_CTS_SKIP_DELAYBUF_PAD OF_CTS_DOWNSIZE_CLK OF_CTS_MAX_SLEW_PS OF_CTS_CAP_MULT
unset OF_CTS_CLK_BUFS OF_CTS_ICG_CELLS
unset OF_CTS_USEFUL_SKEW OF_CTS_CCD_MAX_SHIFT OF_CTS_CCD_HOLD_BORROW OF_CTS_CCD_STAGE_NS
unset OF_CTS_CCD_MAX_BUFS OF_CTS_CCD_TNS_PASS OF_CTS_CCD_BUF
unset OF_RSZ_CONE_POWER_RECOVERY OF_RSZ_D0_ENABLE OF_RSZ_D0_MAX_CAP_FF OF_RSZ_MIN_DRIVE_SUBSTR
unset OF_RSZ_DS_SLACK_NS OF_RSZ_D0_SLACK_NS OF_RSZ_SKIP_UNBUF

if [[ "$MODE" == "openfusion" ]]; then
  # Enable PDK-agnostic OpenFusion C++ extensions (silently ignored on stock OpenROAD binaries)
  export OF_GPL_ICG_WEIGHT=0.60
  export OF_GPL_ICG_DEADZONE_UM=14.0
  export OF_CTS_SKIP_DELAYBUF_PAD=1
  export OF_CTS_DOWNSIZE_CLK=1
  export OF_CTS_CLK_BUFS="sky130_fd_sc_hd__clkbuf_1,sky130_fd_sc_hd__clkbuf_2,sky130_fd_sc_hd__clkbuf_4,sky130_fd_sc_hd__clkbuf_8,sky130_fd_sc_hd__clkbuf_16"
  export OF_CTS_ICG_CELLS="sky130_fd_sc_hd__dlclkp_1,sky130_fd_sc_hd__dlclkp_2,sky130_fd_sc_hd__dlclkp_4"
  export OF_CTS_MAX_SLEW_PS=120
  export OF_CTS_CAP_MULT=1.45
  export OF_CTS_USEFUL_SKEW=1
  export OF_CTS_CCD_BUF="sky130_fd_sc_hd__clkbuf_4"
  export OF_CTS_CCD_STAGE_NS=0.18
  export OF_CTS_CCD_MAX_SHIFT=0.90
  export OF_CTS_CCD_HOLD_BORROW=0.12
  export OF_CTS_CCD_MAX_BUFS=32
  export OF_RSZ_CONE_POWER_RECOVERY=1
  export OF_RSZ_D0_ENABLE=0
  export OF_RSZ_DS_SLACK_NS=0.60
fi

export REPO_ROOT BENCH_ROOT TOP NETLIST_V SDC_FILE OUT_DIR MODE DIE_W DIE_H PIN_TCL WRITE_PINS
export THREADS="${THREADS:-8}"
export GP_DENS="${GP_DENS:-0.62}"
export MAX_UTIL="${MAX_UTIL:-85}"

echo "=== [PnR] design=$DESIGN mode=$MODE die=${DIE_W}x${DIE_H}um netlist=$NETLIST_V ==="
run_timed "$OUT_DIR/time_pnr.txt" \
  "$OPENROAD_BIN" -no_init -exit "$SCRIPT_DIR/run_pnr_sky130.tcl" > "$OUT_DIR/openroad.log" 2>&1

grep -E "STAGE_TIME|OpenFusion|OF_SKY130_|CTS_POST_STATS|OPENROAD_DRVS|OPENROAD_SKY130_DONE" "$OUT_DIR/openroad.log" || true

# Run 100% Pure-OSS OpenRCX PEX RC + Multi-Corner OpenSTA (Base + Miller SI)
"$SCRIPT_DIR/run_pex_sta.sh" "$DESIGN" "$MODE" "$OUT_DIR/routed.odb" "$OUT_DIR/pex_sta"
echo "PNR_AND_PEX_ALL_DONE ${DESIGN} ${MODE}"
