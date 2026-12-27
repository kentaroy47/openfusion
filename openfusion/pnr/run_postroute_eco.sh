#!/usr/bin/env bash
# =============================================================================
# run_postroute_eco.sh — Unified 100% Pure-OSS Post-Route Closed-Loop ECO
#                        with Automated Fresh OpenRCX + Miller-SI Rollback Guard
#
#   Usage:
#     LIB_WC=<slow.lib> LIB_BC=<fast.lib> RCX_RULES=<pdk.rcx_rules> \
#     run_postroute_eco.sh <in_routed.odb> <design.sdc> <out_dir> [balanced|zerodisp|speed]
# =============================================================================
set -euo pipefail

IN_ODB="${1:?usage: run_postroute_eco.sh <in_routed.odb> <design.sdc> <out_dir> [balanced|zerodisp|speed]}"
SDC_FILE="${2:?}"
OUT_DIR="${3:?}"
MODE="${4:-balanced}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OPENROAD_BIN="${OPENROAD_BIN:-openroad}"
PYTHON_BIN="${PYTHON_BIN:-python3}"

: "${LIB_WC:?set LIB_WC=/path/to/slow_setup.lib}"
: "${LIB_BC:?set LIB_BC=/path/to/fast_hold.lib}"
: "${RCX_RULES:?set RCX_RULES=/path/to/pdk.rcx_rules}"

mkdir -p "$OUT_DIR/pre_pex" "$OUT_DIR/post_pex"

echo "=== [1/3] Pre-ECO Pure-OSS OpenRCX + Miller-SI STA (Setup & Hold) ==="
OF_PEX_STA_STANDALONE=1 ODB_FILE="$IN_ODB" SDC_FILE="$SDC_FILE" OUT_DIR="$OUT_DIR/pre_pex" \
  CORNER=wc LIB_FILE="$LIB_WC" RCX_RULES="$RCX_RULES" PYTHON_BIN="$PYTHON_BIN" \
  "$OPENROAD_BIN" -no_init -exit "$REPO_ROOT/openfusion/sta_pex/of_pex_sta.tcl" \
  > "$OUT_DIR/pre_pex/pex_wc.log" 2>&1
grep -E "OF_SI_MILLER_SUMMARY|OF_PEX_STA" "$OUT_DIR/pre_pex/pex_wc.log" || true

OF_PEX_STA_STANDALONE=1 ODB_FILE="$IN_ODB" SDC_FILE="$SDC_FILE" OUT_DIR="$OUT_DIR/pre_pex" \
  CORNER=bc DELAY_TYPE=min LIB_FILE="$LIB_BC" SPEF_FILE="$OUT_DIR/pre_pex/openrcx_wc.spef" \
  PYTHON_BIN="$PYTHON_BIN" \
  "$OPENROAD_BIN" -no_init -exit "$REPO_ROOT/openfusion/sta_pex/of_pex_sta.tcl" \
  > "$OUT_DIR/pre_pex/pex_bc.log" 2>&1
grep -E "OF_SI_MILLER_SUMMARY|OF_PEX_STA" "$OUT_DIR/pre_pex/pex_bc.log" || true

echo "=== [2/3] Pure-OSS Closed-Loop Post-Route ECO (mode=$MODE) ==="
if [[ "$MODE" == "zerodisp" ]]; then
  export ECO_PWR_FIRST=1 ECO_MAX_PASSES=3 ECO_TNS_PCT=100 ECO_RSZ_SEQ="swap"
  ECO_ARG="balanced"
else
  ECO_ARG="$MODE"
fi

IN_ODB="$IN_ODB" SDC_FILE="$SDC_FILE" OUT_DIR="$OUT_DIR" \
  LIB_WC="$LIB_WC" LIB_BC="$LIB_BC" \
  SPEF_WC_SI="$OUT_DIR/pre_pex/openrcx_wc_si_setup.spef" \
  SPEF_BC_SI="$OUT_DIR/pre_pex/openrcx_bc_si_hold.spef" \
  ECO_MODE="$ECO_ARG" THREADS="${THREADS:-8}" \
  "$OPENROAD_BIN" -no_init -exit "$SCRIPT_DIR/of_postroute_eco.tcl" \
  > "$OUT_DIR/openroad_eco.log" 2>&1
grep -E "OF_ECO_STAT|OF_SAFE_PWR_ECO|RSZ-0051|RSZ-0043|OPENROAD_DRVS|OF_POSTROUTE_ECO_DONE" "$OUT_DIR/openroad_eco.log" || true

echo "=== [3/3] Post-ECO Fresh OpenRCX + Miller-SI Rollback Guard ==="
OF_PEX_STA_STANDALONE=1 ODB_FILE="$OUT_DIR/routed.odb" SDC_FILE="$SDC_FILE" OUT_DIR="$OUT_DIR/post_pex" \
  CORNER=wc LIB_FILE="$LIB_WC" RCX_RULES="$RCX_RULES" PYTHON_BIN="$PYTHON_BIN" \
  "$OPENROAD_BIN" -no_init -exit "$REPO_ROOT/openfusion/sta_pex/of_pex_sta.tcl" \
  > "$OUT_DIR/post_pex/pex_wc.log" 2>&1
grep -E "OF_SI_MILLER_SUMMARY|OF_PEX_STA" "$OUT_DIR/post_pex/pex_wc.log" || true

OF_PEX_STA_STANDALONE=1 ODB_FILE="$OUT_DIR/routed.odb" SDC_FILE="$SDC_FILE" OUT_DIR="$OUT_DIR/post_pex" \
  CORNER=bc DELAY_TYPE=min LIB_FILE="$LIB_BC" SPEF_FILE="$OUT_DIR/post_pex/openrcx_wc.spef" \
  PYTHON_BIN="$PYTHON_BIN" \
  "$OPENROAD_BIN" -no_init -exit "$REPO_ROOT/openfusion/sta_pex/of_pex_sta.tcl" \
  > "$OUT_DIR/post_pex/pex_bc.log" 2>&1
grep -E "OF_SI_MILLER_SUMMARY|OF_PEX_STA" "$OUT_DIR/post_pex/pex_bc.log" || true

"$PYTHON_BIN" - "$OUT_DIR" "$IN_ODB" <<'PY'
import pathlib, re, shutil, sys
out, in_odb = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
def grab(p):
    m = re.search(r"SI_R2R=([+-]?[0-9.]+)\s+ns\s+\(TNS=([+-]?[0-9.]+)\s+NVE=(\d+)", p.read_text(errors="replace"))
    return (float(m.group(1)), float(m.group(2)), int(m.group(3))) if m else (None, None, None)
w0, t0, _ = grab(out / "pre_pex" / "pex_wc.log")
w1, t1, _ = grab(out / "post_pex" / "pex_wc.log")
h1, _, _  = grab(out / "post_pex" / "pex_bc.log")
print(f"OF_GUARD_COMPARE: WC_SI Pre=({w0:+.4f}ns, TNS={t0:.1f}) -> Post=({w1:+.4f}ns, TNS={t1:.1f}) | BC_Hold_SI={h1:+.4f}ns")
accepted = (w1 is not None and w0 is not None) and (w1 >= w0 - 0.15) and ((w1 >= w0 - 0.02) or (t1 > t0 * 0.95)) and (h1 is None or h1 >= -0.005)
if accepted:
    print("OF_ECO_GUARD: ACCEPTED")
else:
    print("OF_ECO_GUARD: REJECTED_ROLLBACK (restoring pre-ECO ODB)")
    shutil.copy2(out / "routed.odb", out / "routed_rejected.odb")
    shutil.copy2(in_odb, out / "routed.odb")
PY
