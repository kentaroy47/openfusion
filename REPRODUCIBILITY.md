# Reproducibility Guide

This guide explains how to reproduce every verification test, formal SAT proof, and primary open-source **SkyWater SKY130HD** benchmark in **OpenFusion**, as well as how to run OpenFusion's standalone PEX/SI-STA and post-route ECO flows on your own PDK.

---

## 1. Zero-PDK Release Verification (~25 Seconds)

Runs without downloading any PDK or building OpenROAD:

```bash
# 1. Automated unit tests (Miller-SI math, 12-file patch manifest, link check, strict static NDA/EULA/DRC audit)
make test

# 2. All 4 Yosys SAT formal equivalence proofs (requires Yosys >= 0.38)
make verify-sat
```

Expected output:
- `make test`: `Ran 5 tests ... OK` (including `PASS: Zero proprietary PDK...`).
- `make verify-sat`: `SAT_PROOF_HOIST_CSA_KS32: PASS`, `SAT_PROOF_BOOTH4_DADDA_MAC: PASS`, `SAT_PROOF_AUTO_ICG_SEQ: PASS`, `SAT_PROOF_FMA_SHIFT_COMPOUND: PASS`.

---

## 2. Optional: Build Patched OpenROAD 26Q2 (BSD-3-Clause)

Stock `OpenROAD 26Q2` works out-of-the-box for synthesis, SKY130HD P&R, `OpenRCX`, `OpenFusion-STA` (Miller-SI), and full-reroute post-route ECO. To unlock the PDK-agnostic C++ `gpl`/`cts`/`rsz`/`grt`/`drt-io` extensions (`OF_*` flags, all default-off):

```bash
git clone https://github.com/The-OpenROAD-Project/OpenROAD.git openroad_of
cd openroad_of
git checkout 08f67ee5ecd14db5a42be8c610bbfd1ccf079299
git apply /path/to/openfusion/patches/openroad_26q2_openfusion.patch
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j$(nproc)
```

Verify bit-identical default behavior: running `./build/bin/openroad` with no `OF_*` environment variables produces identical results to upstream `08f67ee5`.

---

## 3. Primary Benchmark Reproduction: SkyWater SKY130HD (`Ibex` + `50k CV32E40P`)

```bash
# 1. Download pinned Apache-2.0 SKY130HD Liberty/LEF/OpenRCX views
make setup

# 2. Reproduce Ibex RV32IMC (Stock vs. OpenFusion synthesis + P&R + OpenRCX Miller-SI STA)
OPENROAD_BIN=/path/to/openroad make synth-ibex pnr-ibex

# 3. Reproduce 50k-cell CV32E40P + FPU (Stock vs. OpenFusion)
OPENROAD_BIN=/path/to/openroad make synth-cv32 pnr-cv32

# 4. Regenerate CSV summaries and benchmark figures
make bench-sky130
```

Outputs are written under `benchmarks/sky130hd/work/` and archived under `benchmarks/sky130hd/results/`.

---

## 4. Running on Any Custom Standard-Cell PDK

### A. Standalone 2.5D OpenRCX + Miller-SI STA
```bash
OF_PEX_STA_STANDALONE=1 \
ODB_FILE=/path/to/routed.odb \
SDC_FILE=/path/to/design.sdc \
LIB_FILE=/path/to/corner.lib \
RCX_RULES=/path/to/pdk.rcx_rules \
OUT_DIR=./pex_si_out \
openroad -no_init -exit openfusion/sta_pex/of_pex_sta.tcl
```

### B. Closed-Loop Post-Route Miller-SI ECO
```bash
# Add ECO_INCR_ROUTE=1 ECO_HALO_UM=2.5 when using the patched OpenROAD binary
LIB_WC=/path/to/slow.lib \
LIB_BC=/path/to/fast.lib \
RCX_RULES=/path/to/pdk.rcx_rules \
SIG_LAYERS="M1-M6" CLK_LAYERS="M3-M6" \
bash openfusion/pnr/run_postroute_eco.sh routed.odb design.sdc ./eco_out
```

### C. Anonymized 65 nm Reference Note
See [`RELEASE_SCOPE.md`](RELEASE_SCOPE.md) for why proprietary PDK views, physical design-rule decks, and commercial scripts from the secondary normalized reference study in Section 2 of [`README.md`](README.md) are excluded from redistribution. All timing, synthesis, CTS/CCD, resynthesis, and Miller-SI algorithms evaluated in that study are identical to the code published in `openfusion/` and `patches/`.
