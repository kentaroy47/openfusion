#!/usr/bin/env bash
# =============================================================================
# run_synth.sh — Pure-OSS SKY130HD Synthesis (Stock Yosys vs OpenFusion Yosys)
#   Usage:
#     run_synth.sh <design: ibex|cv32e40p> <mode: stock|openfusion> [abc_delay_ps] [csa_mode: generic|fa]
# =============================================================================
set -euo pipefail

DESIGN="${1:?usage: run_synth.sh <ibex|cv32e40p> <stock|openfusion> [abc_delay_ps] [generic|fa]}"
MODE="${2:?}"
ABC_DELAY="${3:-}"
CSA_MODE="${4:-generic}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$BENCH_ROOT/../.." && pwd)"
PDK_DIR="$BENCH_ROOT/pdk/sky130hd"
OF_SYNTH_DIR="$REPO_ROOT/openfusion/synth"

YOSYS_BIN="${YOSYS_BIN:-yosys}"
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

LIB_TT="$PDK_DIR/sky130_fd_sc_hd__tt_025C_1v80.lib"
LIB_STOCK="$PDK_DIR/sky130_fd_sc_hd__tt_025C_1v80_stock.lib"
LIB_OF="$PDK_DIR/sky130_fd_sc_hd__tt_025C_1v80_of.lib"

if [[ ! -f "$LIB_TT" ]]; then
  echo "ERROR: Missing SKY130HD Liberty file: $LIB_TT"
  echo "       Run 'make setup' (or bash benchmarks/sky130hd/scripts/setup_sky130hd.sh) first."
  exit 1
fi

if [[ ! -f "$LIB_STOCK" || ! -f "$LIB_OF" ]]; then
  "$PYTHON_BIN" "$OF_SYNTH_DIR/prepare_synth_libs.py" \
    --in-lib "$LIB_TT" --out-stock "$LIB_STOCK" --out-of "$LIB_OF"
fi

if [[ "$DESIGN" == "ibex" ]]; then
  TOP="ibex_bench_top"
  RTL="$BENCH_ROOT/rtl/ibex_bench_top_sv2v.v"
  SDC_FILE="$BENCH_ROOT/constraints/ibex_sky130.sdc"
  DEFAULT_DELAY_STOCK=8500
  DEFAULT_DELAY_OF=7500
elif [[ "$DESIGN" == "cv32e40p" ]]; then
  TOP="cv32e40p_bench_top"
  RTL="$BENCH_ROOT/rtl/cv32e40p_bench_top_sv2v.v"
  SDC_FILE="$BENCH_ROOT/constraints/cv32e40p_sky130.sdc"
  DEFAULT_DELAY_STOCK=12000
  DEFAULT_DELAY_OF=11500
else
  echo "ERROR: unknown design '$DESIGN' (expected ibex or cv32e40p)"
  exit 1
fi

if [[ ! -f "$RTL" ]]; then
  echo "ERROR: Missing benchmark RTL file: $RTL"
  exit 1
fi

if [[ -z "$ABC_DELAY" ]]; then
  if [[ "$MODE" == "stock" ]]; then ABC_DELAY="$DEFAULT_DELAY_STOCK"; else ABC_DELAY="$DEFAULT_DELAY_OF"; fi
fi

TAG="$MODE"
if [[ "$MODE" == "openfusion" && "$CSA_MODE" == "fa" ]]; then
  TAG="openfusion_fa"
fi

OUT="$BENCH_ROOT/work/synth/${DESIGN}_${TAG}"
mkdir -p "$OUT"
cd "$OUT"

# Blackbox stubs for SKY130HD integrated clock-gating cells
cat > sky130_icg_bb.v <<'EOF'
(* blackbox *)
module sky130_fd_sc_hd__sdlclkp_2 (input CLK, input GATE, input SCE, output GCLK);
endmodule
(* blackbox *)
module sky130_fd_sc_hd__dlclkp_1 (input CLK, input GATE, output GCLK);
endmodule
(* blackbox *)
module sky130_fd_sc_hd__dlclkp_2 (input CLK, input GATE, output GCLK);
endmodule
(* blackbox *)
module sky130_fd_sc_hd__dlclkp_4 (input CLK, input GATE, output GCLK);
endmodule
EOF

T_START=$(date +%s%N 2>/dev/null || echo $(( $(date +%s) * 1000000000 )))

if [[ "$MODE" == "stock" ]]; then
  echo "=== [${DESIGN}] Stock Yosys Synthesis (ABC_DELAY=${ABC_DELAY} ps) ==="
  cat > synth_stock.ys <<EOF
read_verilog -lib $OUT/sky130_icg_bb.v
read_verilog -sv $RTL
synth -nofsm -flatten -top $TOP
dfflibmap -liberty $LIB_STOCK
opt_clean
abc -D $ABC_DELAY -liberty $LIB_STOCK
setundef -zero
hilomap -hicell sky130_fd_sc_hd__conb_1 HI -locell sky130_fd_sc_hd__conb_1 LO
splitnets -ports
opt_clean -purge
ltp
stat -liberty $LIB_TT
write_verilog -noattr -noexpr -nohex -nodec $OUT/${TOP}.net.v
EOF
  run_timed time_total.txt "$YOSYS_BIN" -s synth_stock.ys > yosys.log 2>&1
  grep -E "Longest topological path|Number of cells:|Chip area|dlclkp|sdlclkp" yosys.log | tail -n 20 || true

elif [[ "$MODE" == "openfusion" ]]; then
  echo "=== [${DESIGN}] OpenFusion Yosys Synthesis (ABC_DELAY=${ABC_DELAY} ps, CSA=${CSA_MODE}) ==="
  CSA_ARGS="--map-mul --drive 1"
  if [[ "$CSA_MODE" == "generic" ]]; then
    CSA_ARGS="--map-mul --generic"
  fi

  cat > abc_of.script <<EOF
strash
ifraig
balance
&get -n
&st
&if -g -K 6
&put
strash
balance
dch -f
map -D $ABC_DELAY -B 0.2
topo
upsize -D $ABC_DELAY
stime
EOF

  cat > step1.ys <<EOF
read_liberty -lib $LIB_OF
read_verilog -lib $OUT/sky130_icg_bb.v
read_verilog -sv $RTL
hierarchy -check -top $TOP
proc
flatten
opt_expr
opt_clean
check
opt -nodffe -nosdff
wreduce
peepopt
opt_clean
write_json pre_hoist.json
exec -- $PYTHON_BIN $OF_SYNTH_DIR/yosys_arith_hoist.py --in-json pre_hoist.json --out-json post_hoist.json
design -reset
read_json post_hoist.json
alumacc
share
opt
memory -nomap
opt_clean
opt -fast -full
memory_map
opt -full
write_json pre_csa.json
exec -- $PYTHON_BIN $OF_SYNTH_DIR/yosys_csa_macc.py --in-json pre_csa.json --out-json post_csa.json $CSA_ARGS
design -reset
read_json post_csa.json
opt_clean
techmap -map +/techmap.v -map $OF_SYNTH_DIR/sky130_lcu_ks.v
opt -fast
opt_dff
write_json pre_icg.json
EOF

  cat > step2a.ys <<EOF
read_json post_icg.json
dfflibmap -liberty $LIB_OF
opt_clean
abc -liberty $LIB_OF -script $OUT/abc_of.script
setundef -zero
opt_clean -purge
write_json post_abc.json
EOF

  cat > step2b.ys <<EOF
read_json post_abc_clean.json
opt_clean -purge
hilomap -hicell sky130_fd_sc_hd__conb_1 HI -locell sky130_fd_sc_hd__conb_1 LO
splitnets -ports
opt_clean -purge
stat -liberty $LIB_TT
write_verilog -noattr -noexpr -nohex -nodec $OUT/${TOP}.net.v
EOF

  run_timed time_step1.txt "$YOSYS_BIN" -s step1.ys > yosys_step1.log 2>&1
  grep -E "OF_ARITH_HOIST|OF_CSA_MACC" yosys_step1.log || true

  "$PYTHON_BIN" "$OF_SYNTH_DIR/yosys_auto_icg.py" \
    --in-json pre_icg.json --out-json post_icg.json \
    --top "$TOP" --min-bits 4 --max-fanout 32 \
    --icg-cell sky130_fd_sc_hd__dlclkp_2 | tee icg_pass.log

  run_timed time_step2a.txt "$YOSYS_BIN" -s step2a.ys > yosys_step2a.log 2>&1
  grep -E "Delay =|Area =|upsize" yosys_step2a.log | tail -n 10 || true

  "$PYTHON_BIN" "$OF_SYNTH_DIR/clean_dead_icg.py" \
    --in-json post_abc.json --out-json post_abc_clean.json | tee dead_icg.log

  run_timed time_step2b.txt "$YOSYS_BIN" -s step2b.ys > yosys_step2b.log 2>&1
  grep -E "Longest topological path|Number of cells:|Chip area|dlclkp|sdlclkp|__fa_|__ha_" yosys_step2b.log | tail -n 20 || true
else
  echo "ERROR: unknown mode '$MODE'"
  exit 1
fi

T_END=$(date +%s%N 2>/dev/null || echo $(( $(date +%s) * 1000000000 )))
ELAPSED_S=$(awk "BEGIN {printf \"%.2f\", ($T_END - $T_START)/1e9}")
echo "SYNTH_WALL_TIME_S=${ELAPSED_S}" | tee wall_time.txt

# Evaluate Pre-Layout (Zero-Wire Schematic & Fanout-Buffered) STA at TT and SS
if [[ "${SKIP_PRELAYOUT_STA:-0}" != "1" ]] && command -v "$OPENROAD_BIN" >/dev/null 2>&1; then
  STA_OUT="$BENCH_ROOT/work/synth/prelayout_sta_final"
  mkdir -p "$STA_OUT"
  for corner in tt ss; do
    BENCH_ROOT="$BENCH_ROOT" NETLIST="$OUT/${TOP}.net.v" TOP="$TOP" \
      SDC_FILE="$SDC_FILE" CORNER="$corner" LABEL="${DESIGN}_${TAG}" OUT_DIR="$STA_OUT" \
      "$OPENROAD_BIN" -no_init -exit "$SCRIPT_DIR/eval_prelayout_sta.tcl" \
      > "$STA_OUT/${DESIGN}_${TAG}_${corner}.log" 2>&1
    grep -E "PRELAYOUT_STA" "$STA_OUT/${DESIGN}_${TAG}_${corner}.log" || true
  done
fi

echo "SYNTH_DONE ${DESIGN} ${TAG} wall=${ELAPSED_S}s netlist=$OUT/${TOP}.net.v"
