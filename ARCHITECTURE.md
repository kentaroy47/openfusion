# OpenFusion Technical Architecture

OpenFusion is a **100% open-source, PDK-agnostic physical-synthesis, clock-data co-optimization, coupled parasitic extraction, crosstalk-aware STA, and closed-loop surgical post-route ECO framework** built directly on upstream **Yosys + ABC + OpenROAD (26Q2) + OpenRCX + OpenSTA**.

## End-to-End Flow

```mermaid
flowchart LR
    RTL["RTL (Unmodified Verilog)"] --> S1["1. OpenFusion Synthesis\n(Arith Hoist + Shift-Transparent FMA\n+ Compound Prefix + Auto-ICG + Timing ABC)"]
    S1 --> P1["2. OpenFusion Placement\n(Virtual-Only GPL + ICG-to-Sink\nCo-Attraction)"]
    P1 --> C1["3. OpenFusion CTS + CCD\n(Deadband Skew Balance + Clk/ICG Downsize\n+ Leaf-Subdomain 4-Pass TNS Useful Skew)"]
    C1 --> R1["4. Route + In-Place Logic/Buf Compaction\n(FuncExpr Bool Remap + Batched Buf Condense\n+ Upper-Layer 2S NDR Elevation)"]
    R1 --> X1["5. OpenFusion-PEX (OpenRCX)\n2.5D Coupled SPEF (TT/SS/FF or WC/BC)"]
    X1 --> T1["6. OpenFusion-STA (Miller SI)\nPass-1 Windows -> MCF=1+/-k_SI\n-> Pass-2 SI-Aware OpenSTA"]
    T1 --> E1["7. Surgical Post-Route ECO\n(R2R Miller-SI Sizing/Pin-Swap +\nSafe Power Recovery + Net-Halo Incremental Route)"]
    E1 --> G1["8. Fresh Post-ECO OpenRCX\n+ Miller-SI Rollback Guard"]
    G1 --> SIGN["Signoff-Ready ODB / DEF / SPEF"]
```

## Module Breakdown

### 1. Synthesis Transforms (`openfusion/synth/`)
- **`yosys_arith_hoist.py`**: Hoists conditional arithmetic MUX chains and eliminates width-subsumed redundant adders before `alumacc`.
- **`yosys_csa_macc.py`**: Three-pass datapath fusion engine (all `4/4` Yosys SAT-proven in `benchmarks/sky130hd/scripts/verify_passes_sat.sh`):
  - **Pass 1 (Late-Addend-Aware Shift-Transparent FMA)**: Detects `(A * B) << shift + addend + ci` across constant wire shifts (such as IEEE-754 FMA accumulators), compresses early-arriving Modified Radix-4 Booth partial products first down to 2 carry-save rows, and merges the late-arriving shifted addend in a single 3:2 FA stage — eliminating the intermediate carry-propagate adder.
  - **Pass 2 (Compound Late-Complement Parallel Prefix)**: Computes `-(row_a + row_b) === (~row_a) + (~row_b) + 2 (mod 2^W)` in parallel with the positive Kogge-Stone adder (both fused onto FMA trees and on standalone `|A ± B|` `$alu` units), eliminating serial negation adders on the critical path.
  - **Pass 3 (Multi-Operand CSA + Booth-4 MAC)**: Compresses remaining `$macc`/`$mul` bit-heaps into log-depth CSA trees feeding Kogge-Stone parallel-prefix adders (`sky130_lcu_ks.v`). Recommends `--generic` so ABC optimizes across continuous arithmetic cones without hard-cell arrival walls.
- **`yosys_auto_icg.py` & `clean_dead_icg.py`**: Automatically infers clock-enable register banks onto standard-cell ICGs (`--icg-cell` configurable for any PDK) and prunes constant-disabled/zero-fanout ICGs.

### 2. Optional OpenROAD 26Q2 C++ Extensions (`patches/openroad_26q2_openfusion.patch`)
19 files (`+5,870 / -27` lines), 100% PDK-agnostic, default-off behind `OF_*` environment variables (see [`patches/README.md`](patches/README.md)):
- **GPL (`src/gpl`)**: Dead-zoned ICG-to-sink attraction (`OF_GPL_ICG_WEIGHT`), critical-path chain attraction (`OF_GPL_CRIT_CHAIN`), branch-pressure timing weighting (`OF_GPL_BRANCH_PRESSURE`), and virtual-only high-overflow timing-driven placement (`OF_GPL_KEEP_RESIZE_OVERFLOW`).
- **CTS (`src/cts`)**: Shallow H-tree depth/leaf fanout caps (`OF_CTS_MAX_TREE_DEPTH`, `OF_CTS_MAX_LEAF_SINKS`), deadband structural clock-skew balancing (`OF_CTS_MAX_DELAYBUF_PAD`, `OF_CTS_SKEW_DEADBAND_NS`), bottom-up Liberty-slew clock/ICG downsizing (`OF_CTS_DOWNSIZE_CLK`), and exact-graph bounded useful-skew CCD (`of_run_postroute_ccd`, `OF_CTS_CCD_EXACT_GRAPH`, `OF_CTS_CCD_SUBBANK_SPLIT`, `OF_CTS_CCD_HOLD_SPLIT`, `OF_CTS_CCD_PRESERVE_SPEF`).
- **RSZ (`src/rsz`)**: Live-SPEF critical-path sizer (`OF_RSZ_CRIT_SIZER_SPEF`), exact `FuncExpr` critical pin-swap (`OF_RSZ_PIN_SWAP`), critical debuffer (`OF_RSZ_CRIT_DEBUFFER`), self-load fix (`OF_RSZ_CRIT_SELFLOAD_FIX`), resize-first load-slew cleanup (`OF_RSZ_LOAD_SLEW_RESIZE_FIRST`), anti-bloat rebuffer guard (`OF_RSZ_REBUFFER_CRIT_SLACK_NS`), in-place `FuncExpr` Boolean cut & inverter remapper (`OF_RSZ_BOOL_REMAP`), batched buffer condensation (`OF_RSZ_CONDENSE_BUFS`), and all-cone safe power recovery (`OF_RSZ_CONE_POWER_RECOVERY`).
- **GRT (`src/grt`)**: Critical / Miller-SI victim upper-layer elevation (`OF_GRT_ELEVATE_NETS_FILE`, `OF_GRT_ELEVATE_MIN_LAYER`) with automatic mtime/size reload + upstream `mergeNetsRouting` / `connectRouting` null-safety crash fix.
- **DRT I/O (`src/drt/src/io/io.cpp`)**: Surgical incremental net-halo ECO wire preservation (`OF_DRT_ECO_INCR`, `OF_DRT_ECO_HALO_NETS_FILE`) with dynamic reload and upstream `io::Writer::updateDbConn` partial-NDR null-safety fix.
- **EST (`src/est`)**: Upstream `EST-0104` bug fix clearing `parasitics_invalid_` in `EstimateParasitics::estimateGlobalRouteRC` (`clearParasiticsInvalid()`).

### 3. OpenFusion-PEX & Timing-Window Miller SI (`openfusion/sta_pex/`)
- **`of_pex_sta.tcl`**: Runs OpenRCX 2.5D coupled extraction (`-coupling_threshold 0.1`), dumps Pass-1 OpenSTA switching windows, invokes `of_si_miller.py`, and executes Pass-2 SI-aware OpenSTA (supports standalone mode on any routed `.odb` via `OF_PEX_STA_STANDALONE=1`).
- **`of_si_miller.py`**: Resolves OpenSTA's `1.0×` grounded-coupling blindspot. Handles canonical-order OpenRCX `*CAP` pairs with automatic victim/aggressor orientation from `*CONN` (zero `STA-1653/1655` warnings), computes physical timing-window overlap (`±1.5 × slew` guard) and slew-ratio coupling factor $k_{\mathrm{SI}} \in [0, 1]$, and emits node-level effective SPEFs (`MCF_setup = 1 + k_SI`, `MCF_hold = 1 - k_SI`).
- **`of_audit_spef_corr.py`**: Independent per-net SPEF auditor computing Pearson $r$, total sum ratio, median bias, and P90 error across $C_{\mathrm{total}}$, $C_{\mathrm{gnd}}$, $C_{\mathrm{cc}}$, and $R_{\mathrm{total}}$.

### 4. Closed-Loop Post-Route ECO & Reusable Tcl Libraries (`openfusion/pnr/`)
- **`odb_openfusion.tcl`**: OpenDB Tcl helpers (serial buffer cleanup, spatial ICG co-placement/sizing, post-CTS clock downsizing for stock OpenROAD binaries).
- **`of_multitier_ndr.tcl`**: PDK-agnostic 4-tier `1W` multi-track spacing NDR builder (`OF_SI_5S`..`OF_SI_2S`) reading layer pitch/width/spacing directly from `odb::dbTech` and assigning congestion-safe layer-capped tiers (`5S` upper-only, `4S/3S` mid-upper, `2S` lower-mid) with escaped-slash clock-trunk lookup.
- **`of_crit_clone.tcl`**: PDK-agnostic 2-way spatial critical driver cloner (Liberty `is_sequential`/`is_clock_gate` filtering + `beginEco/commitEco/undoEco` exact RC/hold-guarded rollback).
- **`of_postroute_eco.tcl` & `run_postroute_eco.sh`**: Single-command closed-loop Miller-SI ECO orchestrating Pass-1 `of_pex_sta.tcl` -> R2R-focused setup sizing/pin-swapping + optional live-SPEF critical sizer / pin-swap / debuffer / driver cloning / post-route CCD / 4-tier NDR + safe power recovery + hold closure + incremental/clean reroute -> Pass-2 fresh `of_pex_sta.tcl` + automated rollback guard on timing regression.
