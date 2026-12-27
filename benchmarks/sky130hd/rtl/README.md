# SKY130HD Benchmark RTL Provenance & Wrapper Notes

This directory contains pre-elaborated (`sv2v`) Verilog-2005 benchmark netlists for **zero-friction reproduction** of the OpenFusion SKY130HD RISC-V benchmarks without requiring SystemVerilog front-end plugins in Yosys:

| File | Top Module | Upstream Core | Upstream License | Gate Scale (SKY130HD) |
|---|---|---|---|---|
| `ibex_bench_top_sv2v.v` | `ibex_bench_top` | lowRISC **Ibex** (RV32IMC, single-cycle multiplier, RV32B=None) | Apache-2.0 | ~15k stdcells |
| `cv32e40p_bench_top_sv2v.v` | `cv32e40p_bench_top` | OpenHW Group **CV32E40P** (RV32IMFC) + PULP **CVFPU** (single-cycle IEEE-754 FP32 FMA) | Solderpad v0.51 (Apache-2.0 compatible) | ~50k–63k stdcells |

## Wrapper & Clock-Gate Binding Notes

- Both top wrappers (`ibex_bench_top`, `cv32e40p_bench_top`) expose flat, synthesis-friendly port lists matched to [`../constraints/ibex_sky130.sdc`](../constraints/ibex_sky130.sdc) and [`../constraints/cv32e40p_sky130.sdc`](../constraints/cv32e40p_sky130.sdc), tying off non-functional DFT/scrambling inputs deterministically so Stock Yosys and OpenFusion synthesize identical functional behavior.
- In `cv32e40p_bench_top_sv2v.v`, the architectural `cv32e40p_clock_gate` module binds directly to SkyWater's Apache-2.0 integrated clock-gating cell `sky130_fd_sc_hd__sdlclkp_2` (`CLK`, `GATE`, `SCE`, `GCLK`). All additional register-bank clock gates inferred by `openfusion/synth/yosys_auto_icg.py` use `sky130_fd_sc_hd__dlclkp_2`.
- Full third-party license notices are recorded in [`../../../THIRD_PARTY_NOTICES.md`](../../../THIRD_PARTY_NOTICES.md).
