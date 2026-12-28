# Release Scope & Confidentiality Boundaries

This document defines what is included in the public **OpenFusion** repository and what is intentionally excluded to respect third-party foundry NDAs and commercial EDA EULAs.

## Included (100% Open-Source & Reproducible)

| Category | Location | License |
|---|---|---|
| **Synthesis Transforms** (Arith Hoist, Shift-Transparent Booth-4/Dadda CSA FMA, Compound Late-Complement Prefix, Kogge-Stone LCU, Auto-ICG, Dead-ICG Cleanup) | [`openfusion/synth/`](openfusion/synth/) | Apache-2.0 |
| **2.5D Coupled PEX & Miller-SI STA Engine** (`OpenRCX` wrapper, canonical `*CAP` victim/aggressor timing-window Miller-SI `MCF = 1 ± k_SI`, SPEF correlation auditor) | [`openfusion/sta_pex/`](openfusion/sta_pex/) | Apache-2.0 |
| **PDK-Agnostic Post-Route ECO & Reusable Tcl Libraries** (R2R-focused Miller-SI sizing, live-SPEF critical sizer/pin-swap/debuffer/post-route CCD hooks, 4-tier `1W` spacing NDR `of_multitier_ndr.tcl`, spatial critical cloner `of_crit_clone.tcl`, absolute-slack safe power recovery, surgical incremental halo reroute, rollback guard) | [`openfusion/pnr/`](openfusion/pnr/) | Apache-2.0 |
| **Optional OpenROAD 26Q2 C++ Patch** (`19` PDK-agnostic algorithmic files, `+5,870 / -27` lines, default-off behind `OF_*` flags) | [`patches/openroad_26q2_openfusion.patch`](patches/openroad_26q2_openfusion.patch) | BSD-3-Clause |
| **Primary SKY130HD End-to-End Benchmark Harness & Formal SAT Proofs** (`Ibex RV32IMC`, `CV32E40P + FPU`, `4/4` Yosys SAT proofs, pinned Apache-2.0 SKY130HD setup, pre-layout & post-route CSVs) | [`benchmarks/sky130hd/`](benchmarks/sky130hd/) | Apache-2.0 |
| **Automated Verification & Release Hygiene Tests** (`unittest` suite + strict static NDA/EULA/DRC gate) | [`tests/test_release_suite.py`](tests/test_release_suite.py), [`scripts/audit_public_release.sh`](scripts/audit_public_release.sh) | Apache-2.0 |
| **Engineering Playbook & Reproducibility Docs** | [`skills/openfusion-pnr/SKILL.md`](skills/openfusion-pnr/SKILL.md), [`REPRODUCIBILITY.md`](REPRODUCIBILITY.md), [`RESULTS.md`](RESULTS.md), [`ARCHITECTURE.md`](ARCHITECTURE.md), [`docs/ROADMAP.md`](docs/ROADMAP.md) | Apache-2.0 |

## Intentionally Excluded

To maintain strict foundry NDA and commercial EDA EULA compliance, this repository contains **zero**:

- Proprietary foundry PDKs, process-flavor identifiers, Liberty `.lib`/`.db` files, LEF/GDS views, RC techfiles, DRC/LVS rule decks, or confidential foundry design-rule thresholds.
- Process-node-specific detailed-router pin-access or DRC checker patches (any foundry signoff DRC adaptation stays strictly private).
- Commercial EDA scripts, command logs, tool names, or vendor-specific wrappers.
- Raw industrial 65 nm layouts (`.odb`, `.def`, `.gds`, `.spef`), raw industrial delays/areas/powers, or industrial DRC counts — the secondary anonymized 65 nm validation reports **strictly dimensionless normalized timing and power ratios** (`Commercial Flow = 1.00×`) and dimensionless correlation metrics.
- Internal lab paths, cluster hostnames, or pre-release build artifacts.

Every commit is verified against this boundary with:

```bash
make test    # Runs tests/test_release_suite.py + strict static NDA/EULA/DRC audit
```
