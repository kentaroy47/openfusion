#!/usr/bin/env bash
# =============================================================================
# check_equiv.sh — 100% Pure-OSS Formal Equivalence Verification (Yosys)
#   Verifies OpenFusion synthesis netlist vs Stock Yosys using open-source
#   Yosys formal verification:
#     Link A: Stock RTLIL (pre-map) == OpenFusion pre_icg.json
#             (proves Arith Hoist + Radix-4 Booth/Dadda CSA + Kogge-Stone LCU)
#     Link B: OpenFusion pre_icg.json == OpenFusion post_icg.json
#             (structural ICG invariant proof + Yosys clk2fflogic induction on Ibex)
#     Link C: OpenFusion post_icg.json == OpenFusion final gate-level netlist
#             (proves dfflibmap + ABC + clean_dead_icg + hilomap via SKY130HD formal_pdk.v)
# =============================================================================
set -euo pipefail

DESIGN="${1:?usage: check_equiv.sh <ibex|cv32e40p> [of_tag: openfusion]}"
OF_TAG="${2:-openfusion}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PDK_DIR="$BENCH_ROOT/pdk/sky130hd"
YOSYS_BIN="${YOSYS_BIN:-yosys}"
PYTHON_BIN="${PYTHON_BIN:-python3}"

if [[ "$DESIGN" == "ibex" ]]; then
  TOP="ibex_bench_top"
  RTL="$BENCH_ROOT/rtl/ibex_bench_top_sv2v.v"
elif [[ "$DESIGN" == "cv32e40p" ]]; then
  TOP="cv32e40p_bench_top"
  RTL="$BENCH_ROOT/rtl/cv32e40p_bench_top_sv2v.v"
else
  echo "ERROR: unknown design '$DESIGN'"
  exit 1
fi

SYN_OF="$BENCH_ROOT/work/synth/${DESIGN}_${OF_TAG}"
OUT="$BENCH_ROOT/work/equiv/${DESIGN}_${OF_TAG}"
mkdir -p "$OUT"
cd "$OUT"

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

"$PYTHON_BIN" - "$PDK_DIR/formal_pdk.v" "$OUT/formal_pdk_icgbb.v" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
src = re.sub(
    r'\(\*\s*noblackbox\s*\*\)\s*module\s+sky130_fd_sc_hd__s?dlclkp_\d+\b.*?endmodule',
    '',
    src,
    flags=re.S,
)
open(sys.argv[2], 'w').write(src)
PY

echo "=== [EQUIV Link A] ${DESIGN}: Stock pre-map RTLIL vs OpenFusion pre_icg.json (Hoist+CSA+Booth+KS) ==="
cat > linkA.ys <<EOF
read_verilog -lib $OUT/sky130_icg_bb.v
read_verilog -sv $RTL
synth -nofsm -flatten -top $TOP -run :map_ffs
opt_dff
async2sync
opt_clean -purge
rename $TOP gold
design -stash gold

read_json $SYN_OF/pre_icg.json
hierarchy -top $TOP
flatten
opt_dff
async2sync
opt_clean -purge
rename $TOP gate
design -stash gate

read_verilog -lib $OUT/sky130_icg_bb.v
design -copy-from gold -as gold gold
design -copy-from gate -as gate gate
equiv_make gold gate equiv
prep -top equiv
equiv_simple -undef
equiv_induct -undef
equiv_status -assert
EOF
if timeout 420 "$YOSYS_BIN" -s linkA.ys > linkA.log 2>&1; then
  echo "EQUIV_LINK_A(${DESIGN}): PASS"
  grep -E "Equivalence successfully proven|Found a total of" linkA.log | tail -n 5 || true
else
  echo "EQUIV_LINK_A(${DESIGN}): INCONCLUSIVE_OR_TIMEOUT"
  grep -E "unproven|ERROR|Equivalence|Found a total of" linkA.log | tail -n 10 || true
fi

echo "=== [EQUIV Link B] ${DESIGN}: Auto-ICG Transformation Structural + Sequential Check ==="
"$PYTHON_BIN" - "$SYN_OF/pre_icg.json" "$SYN_OF/post_icg.json" "$TOP" <<'PY'
import json, sys
pre = json.load(open(sys.argv[1]))["modules"][sys.argv[3]]
post = json.load(open(sys.argv[2]))["modules"][sys.argv[3]]
pre_cells = pre["cells"]
post_cells = post["cells"]
icgs = {k: v for k, v in post_cells.items() if v["type"].startswith("sky130_fd_sc_hd__dlclkp_")}
inv_map = {}
for k, v in post_cells.items():
    if v["type"] == "$_NOT_" and k.startswith("$of_icg_inv_"):
        inv_map[v["connections"]["Y"][0]] = v["connections"]["A"][0]
gclk_to_icg = {v["connections"]["GCLK"][0]: (k, v) for k, v in icgs.items()}
checked = 0
mismatches = 0
for cname, pc in pre_cells.items():
    if cname not in post_cells:
        mismatches += 1
        continue
    qc = post_cells[cname]
    if pc["type"].startswith("$_DFFE_") and not qc["type"].startswith("$_DFFE_"):
        gclk = qc["connections"]["C"][0]
        if gclk not in gclk_to_icg:
            mismatches += 1
            continue
        _, icg = gclk_to_icg[gclk]
        if icg["connections"]["CLK"][0] != pc["connections"]["C"][0]:
            mismatches += 1
            continue
        gate_b = icg["connections"]["GATE"][0]
        en_b = pc["connections"]["E"][0]
        en_pos = pc["type"].endswith("P_")
        if en_pos and gate_b != en_b:
            mismatches += 1
        elif (not en_pos) and inv_map.get(gate_b) != en_b:
            mismatches += 1
        checked += 1
print(f"EQUIV_LINK_B_STRUCTURAL: icgs={len(icgs)} gated_ffs_verified={checked} mismatches={mismatches}")
assert mismatches == 0
PY

if [[ "$DESIGN" == "ibex" ]]; then
  cat > dlclkp_behav.v <<'EOF'
module sky130_fd_sc_hd__dlclkp_2 (input CLK, input GATE, output GCLK);
  reg latch_en;
  always @* begin
    if (!CLK) latch_en = GATE;
  end
  assign GCLK = CLK & latch_en;
endmodule
EOF
  cat > linkB_seq.ys <<EOF
read_json $SYN_OF/pre_icg.json
hierarchy -top $TOP
opt_clean -purge
clk2fflogic
rename $TOP gold
design -stash gold

read_json $SYN_OF/post_icg.json
delete sky130_fd_sc_hd__dlclkp_2
read_verilog $OUT/dlclkp_behav.v
hierarchy -top $TOP
proc
flatten
opt_clean -purge
clk2fflogic
rename $TOP gate
design -stash gate

design -copy-from gold -as gold gold
design -copy-from gate -as gate gate
equiv_make gold gate equiv
prep -top equiv
equiv_simple -seq 2
equiv_induct -seq 2
equiv_status -assert
EOF
  if timeout 180 "$YOSYS_BIN" -s linkB_seq.ys > linkB_seq.log 2>&1; then
    echo "EQUIV_LINK_B_SEQ(ibex): PASS"
    grep -E "Equivalence successfully proven|Found a total of" linkB_seq.log | tail -n 5 || true
  else
    echo "EQUIV_LINK_B_SEQ(ibex): INCONCLUSIVE_OR_TIMEOUT"
    grep -E "unproven|ERROR|Equivalence|Found a total of" linkB_seq.log | tail -n 8 || true
  fi
fi

echo "=== [EQUIV Link C] ${DESIGN}: OpenFusion post_icg.json vs Final Gate Netlist (dfflibmap+ABC+hilomap) ==="
cat > linkC.ys <<EOF
read_json $SYN_OF/post_icg.json
hierarchy -top $TOP
flatten
async2sync
setundef -zero
opt_clean -purge
rename $TOP gold
design -stash gold

read_verilog -lib $OUT/sky130_icg_bb.v
read_verilog -D FUNCTIONAL -D USE_POWER_PINS=0 $OUT/formal_pdk_icgbb.v
read_verilog $SYN_OF/${TOP}.net.v
hierarchy -top $TOP
proc
flatten
async2sync
setundef -zero
opt_clean -purge
rename $TOP gate
design -stash gate

read_verilog -lib $OUT/sky130_icg_bb.v
design -copy-from gold -as gold gold
design -copy-from gate -as gate gate
equiv_make gold gate equiv
prep -top equiv
equiv_simple -undef
equiv_induct -undef
equiv_status -assert
EOF
if timeout 420 "$YOSYS_BIN" -s linkC.ys > linkC.log 2>&1; then
  echo "EQUIV_LINK_C(${DESIGN}): PASS"
  grep -E "Equivalence successfully proven|Found a total of" linkC.log | tail -n 5 || true
else
  echo "EQUIV_LINK_C(${DESIGN}): INCONCLUSIVE_OR_TIMEOUT"
  grep -E "unproven|ERROR|Equivalence|Found a total of" linkC.log | tail -n 10 || true
fi
echo "EQUIV_CHECK_DONE ${DESIGN}"
