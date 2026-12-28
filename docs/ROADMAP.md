# OpenFusion Engineering Roadmap: Closing the Remaining Gap to Commercial EDA

## 1. Delivered in OpenFusion v1.2 (PDK-Agnostic Algorithmic Stack)

Every algorithmic capability below is implemented in this repository, 100% PDK-agnostic, verified by `4/4` Yosys SAT proofs (`make verify-sat`), `tests/test_release_suite.py` (`make test`), end-to-end **SkyWater SKY130HD** benchmarks (`91.9×` faster Ibex detailed route, `0` OpenROAD DRVs vs. `7`, `+43.3–47.9%` post-route Fmax, `-38.7%` total power / `-78.0%` Seq+Clk power), and secondary anonymized 65 nm normalized timing/power validation (`1.012×` Ibex Fmax / `1.21×` power; `0.947×` 50k CV32E40P Fmax):

| ID | Delivered Capability | Implementation in Repo | Verified Impact |
|---|---|---|---|
| **T1.2** | **Virtual-Only High-Overflow `gpl` + Safe Cone Power Recovery + `EST-0104` Fix** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`nesterovPlace.cpp`, `RecoverPower.cc`, `EstimateParasitics.cpp`) | Eliminates premature placement buffer bloat (`-16.8%` cells, `-17.2%` area, `-19.5%` WL on SKY130HD Ibex) and reduces P&R power by `20–39%`. |
| **T1.3** | **Surgical Net-Halo Incremental Post-Route ECO** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`src/drt/src/io/io.cpp`) + [`openfusion/pnr/`](../openfusion/pnr/) | Preserves untouched signal wires outside the dirty-net + spatial halo during post-route ECO so neighbor crosstalk stays intact. |
| **T1.4** | **Leaf-`clkbuf` Sub-Domain Splitting & 4-Pass TNS Useful-Skew CCD** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`TritonCTS.cpp`) | Splits large post-ICG subtrees into leaf `clkbuf` domains with shared-tree hoisting and 4-pass TNS-weighted useful-skew relaxation. |
| **T1.5** | **Late-Addend Shift-Transparent FMA + Compound Late-Complement Prefix (`\|A ± B\|`)** | [`openfusion/synth/yosys_csa_macc.py`](../openfusion/synth/yosys_csa_macc.py) | Fuses `(A×B)<<k + C` and parallel `-sum` in generic gates for continuous ABC optimization (`4/4` Yosys SAT-proven; `1.72–2.37×` SKY130HD pre-layout Fmax). |
| **T2.0** | **Deadband Structural Clock-Skew Balancing** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`LatencyBalancer.cpp`) | Cures large ungated-vs-ICG clock latency skew without jitter over-padding, cutting downstream hold-buffer bloat by `91–95%`. |
| **T2.1** | **In-Place Physical-Aware Boolean Cut & Inverter-Phase Rewriter** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`RecoverPower.cc`) | OpenSTA `FuncExpr` `1–4`-input truth-table cut collapsing & inverter absorption with mathematical self-verification before every netlist mutation. |
| **T2.2** | **Guarded Directional-NLDM Batched Buffer Condensation** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`RecoverPower.cc`) | Removes redundant buffers in cone-disjoint 24-buffer binary-search batches guarded on setup WNS, hold slack, and driver slew. |
| **T2.3** | **Multi-Tier `1W` Spacing NDR & Critical Upper-Layer Elevation** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`GlobalRouter.cpp`, `io.cpp`) + [`openfusion/pnr/of_multitier_ndr.tcl`](../openfusion/pnr/of_multitier_ndr.tcl) | Elevates top crosstalk victims onto upper metal layers with layer-capped `2S–5S` `1W` spacing (`0` lower-layer pin-escape disruption) and fixes upstream `mergeNetsRouting` / partial-NDR writer null-safety. |
| **T2.4** | **Live-SPEF Critical Sizer, Exact Pin-Swapper, Critical Debuffer, Self-Load Fix & Spatial Cloner** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`RecoverPower.cc`, `RepairDesign.cc`, `Rebuffer.cc`) + [`openfusion/pnr/of_crit_clone.tcl`](../openfusion/pnr/of_crit_clone.tcl) | Optimizes deep critical paths directly on live Miller-SI SPEFs (`OF_RSZ_CRIT_SIZER_SPEF`, `OF_RSZ_PIN_SWAP`, `OF_RSZ_CRIT_DEBUFFER`), attempts resize-first load-slew repair, and spatially clones overloaded drivers — closing 50k CV32E40P normalized Fmax from `0.83×` to **`0.947×`**. |
| **T2.5** | **Shallow H-Tree Caps, Exact-Graph Post-Route CCD & Critical-Chain GPL** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`HTreeBuilder.cpp`, `TritonCTS.cpp`, `TritonCTS.i`, `nesterovBase.cpp`, `timingBase.cpp`) | Caps H-tree depth/leaf fanout (cutting anonymized 65 nm Ibex normalized power from `1.48×` to **`1.21×`**), adds live-SPEF `of_run_postroute_ccd` with sub-bank/hold splitting, and adds critical-path chain attraction + branch-pressure weights in `gpl`. |

---

## 2. Where Commercial Flows Still Lead (Remaining Next-Generation Ceilings)

OpenFusion exceeds commercial normalized P&R Fmax on scalar RISC-V (`Ibex`: **`1.012×`**, `1.21×` power) and reaches **`0.947×`** on 50k `CV32E40P + FPU` (`+33%` over stock OpenROAD) while delivering `43–48%` post-route Fmax and `-38.7%` power gains on open SKY130HD. Two clear algorithmic gaps remain candidly open:

1. **Clock-Network Dynamic Power (`1.21–1.61×` Normalized Power Gap on Anonymized 65 nm)**: Shallow CTS + ICG sizing already halved the Ibex power gap (`1.48× → 1.21×`), yet commercial CTS still leads via legalizer ICG bank compaction and multi-bit flip-flop (`MBFF`) banking.
2. **Final ~5% Deep Single-Cycle FPU Closure & Native Waveform SI**: External 2-pass Miller SPEF scaling (`MCF = 1 ± k_SI`) tracks coupled SI tightly (`r = 0.987–0.991`, `2.5–16×` tighter than stock OpenSTA), but still cannot run inside the router's inner loop or model non-linear aggressor-slew pushout (`DTrans`). Closing the final `~5%` on 50k CV32E40P requires placement-aware local non-compressor Boolean resynthesis and full multi-stage useful-skew balancing.

### Remaining Frontier Upgrades *(Tier 3)*

| ID | Capability Upgrade | Target Upstream Modules | Expected Impact |
|---|---|---|---|
| **T3.1** | **Native C++ Aggressor-Waveform / CCS-Noise SI Engine** | OpenSTA `src/sta/dcalc/` | Replaces external 2-pass Miller SPEF rewriting with native coupled delay + slew-degradation (`DTrans`) inside `GraphDelayCalc` (`~15×` faster, unlocks SI-aware routing). |
| **T3.2** | **Legalizer ICG Bank Packing & Multi-Bit Flip-Flop (`MBFF`) Banking** | OpenROAD `src/dpl/`, `src/cts/` | Packs clock-gated register banks tightly and halves clock-sink pin cap to close the remaining `1.21–1.37×` clock-network power gap. |
| **T3.3** | **Arrival-Aware Local Cut Resynthesis (Preserving Arithmetic Compressors)** | `Yosys/ABC ↔ OpenDB` | Rewrites inverter-heavy glue cones with live post-place arrival times and per-cut formal SAT equivalence while keeping multiplier/FMA compressor trees intact. |
| **T3.4** | **Incremental Halo `OpenRCX` + ICG-Aware Vectorless Power** | OpenROAD `src/rcx/`, OpenSTA `src/sta/power/Power.cc` | Sub-second dirty-net parasitic updates for interactive ECO and accurate clock-gated dynamic power estimation inside `rsz`. |

### Tier 3 — Ecosystem-Scale Directions

- **Unified Physical-Synthesis Frontend (`Yosys ↔ OpenDB ↔ GPL`)**: Placement-aware multi-output supergate mapping, hierarchical FSM clock-gating extraction, and ICG-safe sequential retiming with formal equivalence guidance.
- **Native Concurrent Multi-Corner Multi-Mode (`MCMM`) Optimization**: Simultaneous gradient/move scoring across 8–16 PVT/RC corners across `gpl`, `cts`, `rsz`, and `drt`.
- **Advanced-Node & 3D-IC Scalability**: Macro-heavy floorplan convergence and IR/EM-aware co-optimization.

## Contributing

Contributions targeting **Tier 2.5–2.8**—especially native OpenSTA waveform-SI (`T2.5`), shallow CTS / `MBFF` banking (`T2.6`), and critical-path atomic debuffering (`T2.7`)—are warmly welcomed via pull requests and upstream OpenROAD/Yosys RFCs.
