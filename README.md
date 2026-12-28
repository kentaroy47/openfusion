<div align="center">

# OpenFusion

**Drop-in Physical Synthesis, Useful-Skew CTS & Crosstalk-Aware (Miller-SI) ECO for `Yosys` + `OpenROAD`**

*100% open-source, PDK-agnostic optimization layer for `Yosys` + `OpenROAD 26Q2` + `OpenRCX` + `OpenSTA` — zero RTL edits, default-off C++ extensions, 4/4 SAT-verified.*

[![Scripts: Apache-2.0](https://img.shields.io/badge/Scripts-Apache--2.0-blue.svg)](LICENSE)
[![Patch: BSD-3-Clause](https://img.shields.io/badge/OpenROAD_Patch-BSD--3--Clause-green.svg)](patches/LICENSE)
[![PDK: SKY130HD](https://img.shields.io/badge/Primary_PDK-SkyWater_SKY130HD-orange.svg)](#1-primary-benchmark-skywater-sky130hd-100-open-source--reproducible)
[![Formal: 4/4 SAT + Tests](https://img.shields.io/badge/Verification-4%2F4_SAT_%2B_Tests-success.svg)](tests/test_release_suite.py)

[SKY130HD Benchmarks](#1-primary-benchmark-skywater-sky130hd-100-open-source--reproducible) • [Quick Start](#quick-start) • [65 nm Normalized Ref](#2-anonymized-65-nm-reference-normalized-timing--power-only) • [Configuration](#configuration--environment-variables) • [日本語概要](#japanese-summary)

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero_benchmark_dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero_benchmark_light.png">
    <img alt="OpenFusion Primary SkyWater SKY130HD Benchmarks and Anonymized 65 nm Normalized Reference" src="docs/assets/hero_benchmark_light.png" width="100%">
  </picture>
</p>

| **SKY130HD Post-Route Fmax (`+43–48%`)** | **SKY130HD Power (`-39%` to `-78%`)** | **`91.9×` Faster DRT & `0` DRVs** | **SKY130HD Pre-Layout (`2.37×` Fmax)** |
|---|---|---|---|
| **Ibex Post-Route PEX RC (TT)**:<br>Base: `62.4` → **`92.3 MHz`** (`+47.9%`)<br>Miller-SI: `56.6` → **`81.1 MHz`** (`+43.3%`) | **Ibex Post-Route OpenSTA Power**:<br>Total: `143.0` → **`87.6 mW`** (`-38.7%`)<br>Seq+Clk: `17.7` → **`3.88 mW`** (`-78.0%`) | **Ibex Detailed Route (`550×550 µm`)**:<br>Stock: `9h 27m` (`7` DRVs, `2.28 m` WL)<br>OpenFusion: **`6m 10s`** (**`0` DRVs**, `-19.5%` WL) | **Zero-Wire Schematic OpenSTA**:<br>Ibex: **`2.37×`** TT / **`3.36×`** SS Fmax<br>50k CV32: **`1.72×`** Fmax, **`-60%`** power |

> **Try it in 30 seconds** (zero PDK required for tests & SAT proofs; full SKY130HD Ibex takes ~15 min):
> ```bash
> make test && make verify-sat                            # Unit tests + strict NDA audit + 4/4 Yosys SAT proofs
> make setup && OPENROAD_BIN=/path/to/openroad make synth-ibex pnr-ibex   # Reproduce SKY130HD Ibex end-to-end
> ```

---

### What OpenFusion Adds to `Yosys` + `OpenROAD`

| Stage | Key Capabilities | Code Location |
|---|---|---|
| **RTL Datapath & Auto-ICG Synthesis** | Arithmetic hoisting, late-addend shift-transparent FMA (`(A×B)<<k + C`), compound late-complement prefix adder (`\|A ± B\|`), Modified Radix-4 Booth / Dadda CSA + Kogge-Stone parallel-prefix adder, and automatic clock-gate (ICG) inference (`4/4` Yosys SAT-proven) | [`openfusion/synth/`](openfusion/synth/) |
| **Placement & In-Place Resynthesis (`gpl` / `rsz`)** | Dead-zoned ICG-to-sink attraction, critical-path chain attraction & branch-pressure timing weighting, virtual-only high-overflow placement, in-place `FuncExpr` Boolean cut & inverter-phase remapping, live-SPEF critical sizer, exact critical pin-swap, critical debuffer & self-load fix, resize-first load-slew repair, anti-bloat rebuffer guard, batched buffer condensation, and all-cone safe power recovery | [`patches/`](patches/README.md) (`src/gpl`, `src/rsz`, `src/est`) |
| **Clock Tree & Useful-Skew CCD (`cts`)** | Shallow H-tree depth/leaf caps, deadband structural clock-skew balancing, bottom-up Liberty-slew clock/ICG downsizing, and exact-graph bounded useful-skew CCD (`of_run_postroute_ccd`) with leaf-`clkbuf` / sub-bank / hold splitting, live-SPEF preservation, shared-tree hoisting, and 4-pass TNS relaxation | [`patches/`](patches/README.md) (`src/cts`) |
| **Upper-Layer Elevation & Incremental ECO (`grt` / `drt`)** | Critical crosstalk-victim upper-layer elevation paired with PDK-agnostic 4-tier `1W` spacing NDRs (`of_multitier_ndr.tcl`), surgical net-halo incremental ECO wire preservation with dynamic halo reload, and upstream `GlobalRouter` / `drt::io::Writer` crash/null-safety fixes | [`patches/`](patches/README.md) (`src/grt`, `src/drt/io`), [`openfusion/pnr/`](openfusion/pnr/) |
| **Coupled PEX, Miller-SI STA & Closed-Loop ECO** | `OpenRCX` 2.5D coupled SPEF → canonical `*CAP` timing-window Miller coupling factor (`1 ± k_SI`), reg-to-reg focused live-SPEF sizing/pin-swap/debuffer/spatial driver cloning (`of_crit_clone.tcl`), post-route CCD, same-pin-geometry halo preservation, and fresh-PEX rollback guard | [`openfusion/sta_pex/`](openfusion/sta_pex/), [`openfusion/pnr/`](openfusion/pnr/) |

### Positioning vs. Existing Open-Source & Agentic EDA

| Approach | Scope | Upstream Compatible | Coupled Crosstalk-SI & Multi-Corner | In-Place P&R Boolean Resynth | Reproducible Open PDK |
|---|---|:---:|:---:|:---:|:---:|
| Stock `Yosys + OpenROAD 26Q2` | RTL-to-GDS | Yes | No (`1.0× C_cc` grounded) | No | SKY130HD |
| Standalone Agentic P&R *(e.g., [Agentic-EDA](https://github.com/lamda-bbo/Agentic-EDA))* | Gate-to-GDS *(P&R only)* | No *(custom solver)* | Single-corner non-SI | **Yes** *(custom solver)* | Academic PDKs |
| Commercial Physical Synthesis | RTL-to-GDS | Proprietary | **Yes** | **Yes** | Commercial PDKs |
| **OpenFusion (Ours)** | **Full RTL-to-GDS** | **Yes (`Yosys + OpenROAD`)** | **Yes (`OpenRCX + Miller-SI`)** | **Yes (`FuncExpr` remap + buf condense)** | **SKY130HD (Apache-2.0)** |

---

<a id="1-primary-benchmark-skywater-sky130hd-100-open-source--reproducible"></a>
## 1. Primary Benchmark: SkyWater SKY130HD (100% Open-Source & Reproducible)

Every synthesis pass, physical optimization, 2.5D coupled extraction (`OpenRCX`), and timing-window Miller-SI STA run below uses **Apache-2.0 SkyWater SKY130HD** with zero proprietary files. Pre-layout schematic and post-route coupled PEX RC results are strictly separated.

### A. Post-Route Full RTL-to-GDS (Ibex RV32IMC, `550×550 µm` Die, `10 ns` Target)

Measured on routed OpenDB via `OpenRCX` 2.5D coupled extraction (`-coupling_threshold 0.1`) and `OpenFusion-STA` (`α_setup = 0.85`, `α_hold = 0.70`, [`sky130_postroute_ibex.csv`](benchmarks/sky130hd/results/sky130_postroute_ibex.csv)):

| Metric *(SKY130HD Post-Route Coupled PEX RC)* | Stock Pure-OSS *(Yosys + OpenROAD)* | **OpenFusion Pure-OSS** | **Delta** |
|---|---:|---:|---:|
| **Detailed Route Wall Time** ↓ | `9h 27m` (`34,023 s`) | **`6m 10s`** (`370 s`) | **`91.9×` faster** |
| **OpenROAD Router DRVs** ↓ | `7` | **`0`** | **`-100%` (`0` DRVs)** |
| **Standard Cells / Area (`Util`)** ↓ | `20,583` / `167,557 µm²` (`60.0%`) | **`17,133` / `138,674 µm²` (`49.6%`)** | **`-16.8%` cells / `-17.2%` area** |
| **Auto-ICGs / Clock Buffers** | `0` / `137` | **`73` / `74`** | **`-46.0%` clkbufs** |
| **Routed Wirelength** ↓ | `2.28 m` (`2,276,199 µm`) | **`1.83 m` (`1,832,559 µm`)** | **`-19.5%` shorter WL** |
| **TT 1.80V Grounded OpenSTA (`1.0× C_cc`)** ↑ | `-6.023 ns` (**`62.4 MHz`**) / TNS `-1,590 ns` | **`-0.831 ns` (`92.3 MHz`) / TNS `-8.13 ns`** | **`+47.9%` Fmax / `-99.5%` TNS** |
| **TT 1.80V Coupled Miller-SI STA (`1 + k_SI`)** ↑ | `-7.673 ns` (**`56.6 MHz`**) / TNS `-3,016 ns` | **`-2.333 ns` (`81.1 MHz`) / TNS `-186.7 ns`** | **`+43.3%` Fmax / `-93.8%` TNS** |
| **SS 1.40V Coupled Miller-SI STA** ↑ | `-71.085 ns` (`12.3 MHz`) | **`-40.484 ns` (`19.8 MHz`)** | **`+60.6%` Fmax** |
| **FF 1.95V Coupled Miller-SI Hold** ↑ | `+0.185 ns` (`0` viol) | **`+0.062 ns` (`0` viol)** | **`0` hold viol** |
| **TT 1.80V OpenSTA Power (Total / Seq+Clk)** ↓ | `143.0 mW` (`17.67 mW`) | **`87.6 mW` (`3.88 mW`)** | **`-38.7%` total / `-78.0%` Seq+Clk** |

### B. Pre-Layout Synthesis (Zero-Wire Fanout-Buffered Schematic OpenSTA)

Measured on identical unmodified Verilog RTL ([`sky130_synthesis_prelayout.csv`](benchmarks/sky130hd/results/sky130_synthesis_prelayout.csv)):

| Benchmark (`Target`) | Flow | Stdcells | Area (µm²) ↓ | Auto-ICGs | Depth ↓ | TT 1.80V WNS ↑ | TT 1.80V Fmax ↑ | SS 1.40V Fmax ↑ | TT Power: Total / Seq+Clk ↓ |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **Ibex RV32IMC** (`10 ns`) | Stock Yosys | `15,474` | `125,962` | `0` | `45` | `-11.86 ns` | `45.7 MHz` | `7.8 MHz` | `51.4 mW` / `10.6 mW` |
| | **OpenFusion** | **`14,857`** | **`115,460`** (`-8.3%`) | **`73`** | `44` | **`+0.76 ns`** | **`108.3 MHz` (`2.37×`)** | **`26.2 MHz` (`3.36×`)** | **`44.1 mW` (`-14%`) / `2.67 mW` (`-75%`)** |
| **CV32E40P + FPU** (`15 ns`) | Stock Yosys | `54,771` | `407,915` | `2` | `112` | `-21.58 ns` | `27.3 MHz` | `5.7 MHz` | `10.7 mW` / `4.21 mW` |
| | **OpenFusion** | `63,107` | **`403,665`** (`-1.0%`) | **`141`** | **`76`** (`-32%`) | **`-6.23 ns`** | **`47.1 MHz` (`1.72×`)** | **`10.2 MHz` (`1.80×`)** | **`4.28 mW` (`-60%`) / `2.12 mW` (`-50%`)** |

---

<a id="quick-start"></a>
## Quick Start

**Prerequisites**: `Yosys >= 0.38`, `OpenROAD 26Q2` (stock binary works out-of-the-box; apply [`patches/`](patches/README.md) for optional C++ extensions), `Python >= 3.8` (`pip install -r requirements.txt`).

```bash
# 1. Fetch pinned Apache-2.0 SKY130HD PDK views and verify RTL wrappers
make setup

# 2. Run release unit tests + strict NDA/EULA/DRC audit (~2 s) and all 4 Yosys SAT proofs (~20 s)
make test
make verify-sat

# 3. Reproduce Stock vs. OpenFusion synthesis + P&R + OpenRCX Miller-SI STA on Ibex (~15 min, 8 threads)
OPENROAD_BIN=/path/to/openroad make synth-ibex pnr-ibex

# 4. Run standalone 2.5D OpenRCX + Miller-SI STA or closed-loop post-route ECO on any routed .odb (any PDK)
OF_PEX_STA_STANDALONE=1 ODB_FILE=routed.odb SDC_FILE=design.sdc LIB_FILE=corner.lib \
  RCX_RULES=pdk.rcx_rules OUT_DIR=./pex_si openroad -no_init -exit openfusion/sta_pex/of_pex_sta.tcl

LIB_WC=corner_max.lib LIB_BC=corner_min.lib RCX_RULES=pdk.rcx_rules \
  bash openfusion/pnr/run_postroute_eco.sh routed.odb design.sdc ./eco_out
```

---

<a id="2-anonymized-65-nm-reference-normalized-timing--power-only"></a>
## 2. Anonymized 65 nm Reference (Normalized Timing & Power Only)

As a secondary cross-node check, the same PDK-agnostic OpenFusion synthesis, CTS/CCD, in-place resynthesis, and Miller-SI ECO algorithms were evaluated on an **anonymized mature 65 nm bulk CMOS node** against a commercial reference flow across the same two unmodified RISC-V CPUs (`Ibex RV32IMC` `14k` and `CV32E40P + IEEE-754 FPU` `50k`). Per [`RELEASE_SCOPE.md`](RELEASE_SCOPE.md), **only dimensionless normalized post-route coupled PEX RC+SI Fmax and vectorless TT power ratios (`Commercial Reference = 1.00×`)** are reported—no PDK views, physical design rules, or raw node metrics are included.

| CPU *(Anonymized 65 nm Post-Route Coupled PEX RC+SI)* | Flow | Same-Netlist P&R<br>Norm. WC Fmax ↑ / Norm. TT Power ↓ | Full RTL-to-GDS<br>Norm. WC Fmax ↑ / Norm. TT Power ↓ |
|---|---|---:|---:|
| **Ibex RV32IMC** (`14k` cells) | **Commercial Reference** | **`1.00×`** / **`1.00×`** | **`1.00×`** / **`1.00×`** |
| | Stock `Yosys + OpenROAD` | `0.81×` / `1.85×` | `0.43×` / `7.10×` |
| | **OpenFusion** | **`1.012×`** / **`1.21×`** | **`0.75×`** (`1.73×` vs. Stock) / **`1.74×`** (`-75.5%` vs. Stock) |
| **CV32E40P + FPU** (`50k` cells) | **Commercial Reference** | **`1.00×`** / **`1.00×`** | **`1.00×`** / **`1.00×`** |
| | Stock `Yosys + OpenROAD` | `0.71×` / `2.01×` | `0.28×` / `5.64×` |
| | **OpenFusion** | **`0.947×`** (`+33%` vs. Stock) / **`1.61×`** *(low-power mode `1.37×`)* | **`0.51×`** (`1.80×` vs. Stock) / **`2.09×`** (`-63.0%` vs. Stock) |

- **Out-of-Sample Pure-OSS PEX / Miller-SI Correlation**: Calibrated once on Ibex (`14.3k` nets) and evaluated out-of-sample on 50k-cell CV32E40P (`55.8k–73.2k` nets), `OpenRCX` achieved $C_{\text{total}}$ Pearson **`r = 0.987–0.991`** and $R_{\text{total}}$ **`r = 0.997–0.9999`**, while `OpenFusion-STA` (`1 ± k_SI`) cut worst-case coupled STA error **`2.5×–16×`** vs. stock grounded OpenSTA. All OpenFusion layouts passed `100%` post-route formal LEC.
- **Candid Gap Summary**: On scalar RISC-V (`Ibex`), OpenFusion exceeds commercial P&R timing (`1.012×`) while cutting power to `1.21×`; on 50k `CV32E40P + FPU`, OpenFusion reaches **`0.947×`** of commercial P&R Fmax (`+33%` over stock OpenROAD). Commercial suites still lead on **clock-network dynamic power** (`1.21–1.61×` total power gap, driven by unbanked ICG trays and lack of multi-bit flip-flops `MBFF`) and the final **~5% deep single-cycle IEEE-754 FMA** P&R margin (plus RTL-to-GDS synthesis)—tracked in [`docs/ROADMAP.md`](docs/ROADMAP.md).

---

<a id="configuration--environment-variables"></a>
## Configuration & Environment Variables

All C++ extensions in [`patches/openroad_26q2_openfusion.patch`](patches/openroad_26q2_openfusion.patch) (`19` files, `+5,870 / -27` lines, BSD-3-Clause) are **100% PDK-agnostic** and default to `0` (bit-identical to stock OpenROAD 26Q2):

| Variable | Default | Subsystem | Description |
|---|---:|---|---|
| `OF_GPL_ICG_WEIGHT` / `OF_GPL_ICG_DEADZONE_UM` | `0` / `14.0` | `gpl` | Dead-zoned ICG-to-sink attraction force during Nesterov placement (`OF_GPL_ICG_SUBSTR`) |
| `OF_GPL_CRIT_CHAIN` / `OF_GPL_BRANCH_PRESSURE` | `0` / `0` | `gpl` | Critical-path chain attraction (`OF_GPL_CRIT_PAIRS_FILE`) and branch-pressure timing weighting |
| `OF_GPL_KEEP_RESIZE_OVERFLOW` | `1.0` *(stock)* | `gpl` | Virtual-only timing placement threshold (`0.0` = virtual-only, eliminates early buffer bloat) |
| `OF_CTS_MAX_TREE_DEPTH` / `OF_CTS_MAX_LEAF_SINKS` | stock | `cts` | Shallow high-drive H-tree depth & leaf fanout caps (`HTreeBuilder`) |
| `OF_CTS_MAX_DELAYBUF_PAD` / `OF_CTS_SKEW_DEADBAND_NS` | `0` / `0.16` | `cts` | Deadband structural clock-skew balancing (eliminates unnecessary hold-buffer bloat) |
| `OF_CTS_DOWNSIZE_CLK` / `OF_CTS_CAP_MULT` | `0` / `1.45` | `cts` | Bottom-up Liberty-slew clock/ICG downsizing (`OF_CTS_CLKBUF_LIST`, `OF_CTS_ICG_MAX_SLEW_PS`) |
| `OF_CTS_USEFUL_SKEW` / `OF_CTS_CCD_EXACT_GRAPH` | `0` / `0` | `cts` | Bounded exact-graph useful-skew CCD (`OF_CTS_CCD_LEAF_SUBDOMAINS`, `OF_CTS_CCD_SUBBANK_SPLIT`, `OF_CTS_CCD_HOLD_SPLIT`, `OF_CTS_CCD_PRESERVE_SPEF`, `of_run_postroute_ccd`) |
| `OF_RSZ_CRIT_SIZER_SPEF` / `OF_RSZ_PIN_SWAP` | `0` / `0` | `rsz` | Live-SPEF critical-path cell sizer (`OF_RSZ_PRESERVE_SPEF`) and exact `FuncExpr` critical pin-swapper |
| `OF_RSZ_CRIT_DEBUFFER` / `OF_RSZ_CRIT_SELFLOAD_FIX` | `0` / `0` | `rsz` | Guarded critical-path redundant buffer removal and self-load driver trimming |
| `OF_RSZ_LOAD_SLEW_RESIZE_FIRST` / `OF_RSZ_REBUFFER_CRIT_SLACK_NS` | `0` / off | `rsz` | Resize-first load-slew cleanup (`RepairDesign`) and low-gain/off-critical repeater bloat guard (`Rebuffer`) |
| `OF_RSZ_BOOL_REMAP` / `OF_RSZ_CONDENSE_BUFS` | `0` / `0` | `rsz` | In-place `FuncExpr` Boolean cut & inverter remapping + batched directional-NLDM buffer condensation |
| `OF_RSZ_CONE_POWER_RECOVERY` | `0` | `rsz` | All-cone off-critical safe downsizing (`OF_RSZ_D0_ENABLE`, `OF_RSZ_MIN_DRIVE_SUBSTR`, `OF_RSZ_DOWNSIZE_IN_PLACE`) |
| `OF_GRT_ELEVATE_NETS_FILE` / `OF_GRT_ELEVATE_MIN_LAYER` | `""` / `4` | `grt` | Critical / Miller-SI victim upper-layer elevation with dynamic file reload + `mergeNetsRouting` null-safety fix |
| `OF_DRT_ECO_INCR` / `OF_DRT_ECO_HALO_NETS_FILE` | `0` / `""` | `drt/io` | Surgical net-halo incremental ECO wire preservation with dynamic reload + partial-NDR writer null-safety fix |

---

## Repository Structure

```text
.
├── openfusion/
│   ├── synth/               # Arith Hoist, Shift-Transparent FMA + Compound Prefix CSA, Kogge-Stone Adder, Auto-ICG
│   ├── sta_pex/             # 2.5D OpenRCX wrapper, timing-window Miller-SI (of_si_miller.py), SPEF correlation auditor
│   └── pnr/                 # PDK-agnostic post-route Miller-SI ECO, 4-tier 1W NDR (of_multitier_ndr.tcl), spatial cloner (of_crit_clone.tcl), OpenDB helpers
├── patches/                 # Optional OpenROAD 26Q2 C++ patch (19 PDK-agnostic files, BSD-3-Clause, 100% default-off)
├── skills/openfusion-pnr/   # Distilled surgical P&R & ECO operating manual (SKILL.md) for engineers & LLM agents
├── benchmarks/sky130hd/     # Primary reproducible Ibex & CV32E40P RTL, SDCs, scripts, 4/4 Yosys SAT proofs & CSVs
├── tests/                   # Zero-PDK unittest verification suite (Miller-SI math, patch manifest, links, NDA/EULA gate)
├── scripts/                 # Strict pre-release NDA/EULA/DRC hygiene CI gate (audit_public_release.sh)
├── docs/                    # ROADMAP.md and dark/light benchmark hero figures
├── ARCHITECTURE.md          # End-to-end architecture & module reference
├── RESULTS.md               # Complete SKY130HD tables + anonymized 65 nm normalized timing/power reference
├── REPRODUCIBILITY.md       # Step-by-step zero-PDK, SKY130HD, and custom-PDK reproduction guide
├── RELEASE_SCOPE.md         # Explicit open-source scope & confidentiality boundaries
└── LICENSE                  # Apache-2.0 (scripts/docs/benchmarks); BSD-3-Clause (patches/LICENSE)
```

---

## Documentation & License

- **Architecture**: [`ARCHITECTURE.md`](ARCHITECTURE.md) · **Full Results**: [`RESULTS.md`](RESULTS.md) · **Operating Playbook**: [`skills/openfusion-pnr/SKILL.md`](skills/openfusion-pnr/SKILL.md) · **Reproducibility**: [`REPRODUCIBILITY.md`](REPRODUCIBILITY.md) · **Roadmap**: [`docs/ROADMAP.md`](docs/ROADMAP.md) · **Patch Guide**: [`patches/README.md`](patches/README.md) · **Release Scope**: [`RELEASE_SCOPE.md`](RELEASE_SCOPE.md)
- **License**: Apache-2.0 ([`LICENSE`](LICENSE)) for OpenFusion scripts, benchmarks, and docs; BSD-3-Clause ([`patches/LICENSE`](patches/LICENSE)) for OpenROAD C++ patches; upstream notices in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

---

<a id="japanese-summary"></a>
## 日本語概要

**OpenFusion** は、既存のオープンソース EDA（`Yosys` + `OpenROAD 26Q2` + `OpenRCX` + `OpenSTA`）を置き換えるのではなく、**RTL 無改変のまま**物理合成・自動クロックゲーティング・Useful-Skew CTS・実 SPEF クリティカルサイジング／ピン入替・インプレース論理再マップ・クロストーク（Miller-SI）込み PEX/STA・多階層 1W 間隔 NDR・局所再配線 ECO をドロップイン追加するフレームワークです。すべての C++ 拡張（`patches/`、19 ファイル・BSD-3-Clause）は **100% PDK 非依存・デフォルト無効**（`OF_*` フラグ制御）です。

- **メイン公開ベンチマーク（100% オープン再現可能な SkyWater SKY130HD）**：
  - **配線後フル RTL-to-GDS（`Ibex RV32IMC`・`OpenRCX`＋Miller-SI PEX RC）**：Stock `Yosys + OpenROAD` 比で詳細配線時間を **`91.9×` 高速化（`9時間27分 → 6分10秒`）** しつつ **OpenROAD DRV `7 → 0`**、セル面積 **`-17.2%`**・配線長 **`-19.5%`**、TT Fmax **`+47.9%`（Base `62.4 → 92.3 MHz`） / `+43.3%`（Miller-SI `56.6 → 81.1 MHz`）**、TNS **`-93.8%`**、総電力 **`-38.7%`（`143.0 → 87.6 mW`）・Seq+Clk 電力 `-78.0%`** を達成。
  - **プリレイアウト合成（スケマ・ゼロ配線 OpenSTA）**：`Ibex` で Fmax **`2.37×`**（TT `45.7 → 108.3 MHz`）・Seq+Clk 電力 **`-75%`**、`50k CV32E40P + FPU` で Fmax **`1.72×`**・論理段数 **`-32%`**・総電力 **`-60%`**（全 4 種の合成変換を Yosys SAT で形式証明済み）。
- **匿名 65 nm バルク CMOS での参考検証（タイミング／電力の正規化比のみ）**：
  - 商用基準フローを `1.00×` とした配線後カップリング付き PEX RC+SI 正規化比で、**同一ネットリスト P&R** では `Ibex` **`1.012×` Fmax / `1.21×` 電力**（Stock `0.81× / 1.85×`）、5万セル `CV32E40P + FPU` **`0.947×` Fmax（Stock 比 `+33%`） / `1.61×` 電力**（省電力モード `1.37×`、Stock `0.71× / 2.01×`）。**フル RTL-to-GDS** では Stock 比 **`1.73–1.80×` Fmax**・電力 **`-63% 〜 -75.5%`**。`OpenRCX` 総容量相関 **`r = 0.987–0.991`**、Miller-SI 誤差を Stock OpenSTA 比 **`2.5×–16×`** 縮小。
  - クロック系動的電力（マルチビット FF・ICG バンク密配置の欠如）と 5万セル単サイクル FMA の残り約 5% のタイミング差は今後の課題として [`docs/ROADMAP.md`](docs/ROADMAP.md) に整理しています。
