# OpenFusion Engineering Roadmap: Closing the Remaining Gap to Commercial EDA

## 1. Delivered in OpenFusion v1.1 (PDK-Agnostic Algorithmic Stack)

Every algorithmic capability below is implemented in this repository, 100% PDK-agnostic, verified by `4/4` Yosys SAT proofs (`make verify-sat`), `tests/test_release_suite.py` (`make test`), end-to-end **SkyWater SKY130HD** benchmarks (`91.9×` faster Ibex detailed route, `0` OpenROAD DRVs vs. `7`, `+43.3–47.9%` post-route Fmax, `-38.7%` total power / `-78.0%` Seq+Clk power), and secondary anonymized 65 nm normalized timing/power validation:

| ID | Delivered Capability | Implementation in Repo | Verified Impact |
|---|---|---|---|
| **T1.2** | **Virtual-Only High-Overflow `gpl` + Safe Cone Power Recovery + `EST-0104` Fix** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`nesterovPlace.cpp`, `RecoverPower.cc`, `EstimateParasitics.cpp`) | Eliminates premature placement buffer bloat (`-16.8%` cells, `-17.2%` area, `-19.5%` WL on SKY130HD Ibex) and reduces P&R power by `20–39%`. |
| **T1.3** | **Surgical Net-Halo Incremental Post-Route ECO** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`src/drt/src/io/io.cpp`) + [`openfusion/pnr/`](../openfusion/pnr/) | Preserves untouched signal wires outside the dirty-net + spatial halo during post-route ECO so neighbor crosstalk stays intact. |
| **T1.4** | **Leaf-`clkbuf` Sub-Domain Splitting & 4-Pass TNS Useful-Skew CCD** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`TritonCTS.cpp`) | Splits large post-ICG subtrees into leaf `clkbuf` domains with shared-tree hoisting and 4-pass TNS-weighted useful-skew relaxation. |
| **T1.5** | **Late-Addend Shift-Transparent FMA + Compound Late-Complement Prefix (`\|A ± B\|`)** | [`openfusion/synth/yosys_csa_macc.py`](../openfusion/synth/yosys_csa_macc.py) | Fuses `(A×B)<<k + C` and parallel `-sum` in generic gates for continuous ABC optimization (`4/4` Yosys SAT-proven; `1.72–2.37×` SKY130HD pre-layout Fmax). |
| **T2.0** | **Deadband Structural Clock-Skew Balancing** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`LatencyBalancer.cpp`) | Cures large ungated-vs-ICG clock latency skew without jitter over-padding, cutting downstream hold-buffer bloat by `91–95%`. |
| **T2.1** | **In-Place Physical-Aware Boolean Cut & Inverter-Phase Rewriter** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`RecoverPower.cc`) | OpenSTA `FuncExpr` `1–4`-input truth-table cut collapsing & inverter absorption with mathematical self-verification before every netlist mutation. |
| **T2.2** | **Guarded Directional-NLDM Batched Buffer Condensation** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`RecoverPower.cc`) | Removes redundant buffers in cone-disjoint 24-buffer binary-search batches guarded on setup WNS, hold slack, and driver slew. |
| **T2.3** | **Critical / Miller-SI Victim Upper-Layer Elevation + Upper-Only `2S` NDR** | [`patches/openroad_26q2_openfusion.patch`](../patches/openroad_26q2_openfusion.patch) (`GlobalRouter.cpp`, `io.cpp`) | Elevates top crosstalk victims onto upper metal layers with `2`-track spacing (`0` lower-layer pin-escape disruption) and fixes upstream partial-NDR writer null-safety. |

---

## 2. Where Commercial Flows Still Lead (Remaining Next-Generation Ceilings)

OpenFusion matches commercial normalized P&R Fmax on scalar RISC-V (`Ibex`: `1.002×`) while delivering `43–48%` post-route Fmax and `-38.7%` power gains on open SKY130HD. Two clear algorithmic gaps remain candidly open:

1. **Clock-Network Dynamic Power (`~1.48–1.55×` Normalized Power Gap on Anonymized 65 nm)**: Even after combinational logic/buffer compaction, `clock_network` power remains higher than commercial CTS due to deeper H-tree leaf fanout limits, wider ICG bank dispersion, and lack of multi-bit flip-flop (`MBFF`) banking.
2. **Deep Multi-Stage FPU Closure (`CV32E40P`) & Native Waveform SI**: External 2-pass Miller SPEF scaling (`MCF = 1 ± k_SI`) tracks coupled SI tightly (`r = 0.987–0.991`, `2.5–16×` tighter than stock OpenSTA), but still cannot run inside the router's inner loop or model non-linear aggressor-slew pushout (`DTrans`). On 50k CV32E40P, deep single-cycle IEEE-754 FMA cones still favor commercial timing-driven placement/synthesis co-optimization and critical-path buffer elimination.

### Remaining Frontier Upgrades *(Tier 2.5 & Tier 3)*

| ID | Capability Upgrade | Target Upstream Modules | Expected Impact |
|---|---|---|---|
| **T2.5** | **Native C++ Aggressor-Waveform / CCS-Noise SI Engine** | OpenSTA `src/sta/dcalc/` | Replaces external 2-pass Miller SPEF rewriting with native coupled delay + slew-degradation (`DTrans`) inside `GraphDelayCalc` (`~15×` faster, unlocks SI-aware routing). |
| **T2.6** | **Shallow Leaf-Fanout CTS + Legalizer ICG Packing + Multi-Bit Flip-Flop (`MBFF`) Banking** | OpenROAD `src/dpl/`, `src/cts/` | Cuts clock-tree buffer count `3–5×` and packs clock-gated register banks tightly to close the remaining clock-network power gap. |
| **T2.7** | **Critical-Path Atomic Debuffering & Self-Load Downsizing** | OpenROAD `src/rsz/` | Atomically upsizes upstream drivers while deleting critical-path buffers and trims self-loading over-sized cells on deep datapaths. |
| **T2.8** | **Incremental Halo `OpenRCX` + ICG-Aware Vectorless Power** | OpenROAD `src/rcx/`, OpenSTA `src/sta/power/Power.cc` | Sub-second dirty-net parasitic updates for interactive ECO and accurate clock-gated dynamic power estimation inside `rsz`. |

### Tier 3 — Ecosystem-Scale Directions

- **Unified Physical-Synthesis Frontend (`Yosys ↔ OpenDB ↔ GPL`)**: Placement-aware multi-output supergate mapping, hierarchical FSM clock-gating extraction, and ICG-safe sequential retiming with formal equivalence guidance.
- **Native Concurrent Multi-Corner Multi-Mode (`MCMM`) Optimization**: Simultaneous gradient/move scoring across 8–16 PVT/RC corners across `gpl`, `cts`, `rsz`, and `drt`.
- **Advanced-Node & 3D-IC Scalability**: Macro-heavy floorplan convergence and IR/EM-aware co-optimization.

## Contributing

Contributions targeting **Tier 2.5–2.8**—especially native OpenSTA waveform-SI (`T2.5`), shallow CTS / `MBFF` banking (`T2.6`), and critical-path atomic debuffering (`T2.7`)—are warmly welcomed via pull requests and upstream OpenROAD/Yosys RFCs.
