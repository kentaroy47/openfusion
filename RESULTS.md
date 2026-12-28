# Detailed Benchmark Results

This document provides the complete tables, operating-point comparisons, and formal verification audits supporting [`README.md`](README.md).

All metrics explicitly separate **Pre-Layout Schematic (Zero-Wire Fanout-Buffered OpenSTA)** from **Post-Route Coupled PEX RC + SI** (`OpenRCX` 2.5D extraction + timing-window Miller-SI `OpenFusion-STA`).

---

## 1. Primary Benchmark: SkyWater SKY130HD (100% Open-Source & Reproducible)

Reproducible directly via `make setup && make test && make verify-sat && make synth-ibex pnr-ibex`.

### Table 1A — Post-Route Full RTL-to-GDS Comparison (Ibex RV32IMC, `550×550 µm` Die, `10 ns` Target)

Measured on routed OpenDB via `OpenRCX` 2.5D coupled extraction (`-coupling_threshold 0.1`, `0` `STA-1653/1655` warnings) and `OpenFusion-STA` (`α_setup = 0.85`, `α_hold = 0.70`), archived in [`benchmarks/sky130hd/results/sky130_postroute_ibex.csv`](benchmarks/sky130hd/results/sky130_postroute_ibex.csv):

| Metric *(SKY130HD Post-Route Coupled PEX RC)* | Stock Pure-OSS *(Yosys + OpenROAD)* | **OpenFusion Pure-OSS** | **Improvement** |
|---|---:|---:|---:|
| **Detailed Route Wall Time** ↓ | `34,023 s` (`9h 27m`) | **`370 s` (`6m 10s`)** | **`91.9×` faster** |
| **OpenROAD Router DRVs** ↓ | `7` | **`0`** | **`-100%`** |
| **Standard Cells** ↓ | `20,583` | **`17,133`** | **`-16.8%`** |
| **Stdcell Area (`Core Util`)** ↓ | `167,557 µm²` (`60.0%`) | **`138,674 µm²` (`49.6%`)** | **`-17.2%`** |
| **Auto-ICGs / Clock Buffers** | `0` / `137` | **`73` / `74`** | **`-46.0%` clkbufs** |
| **Routed Wirelength** ↓ | `2,276,199 µm` (`2.28 m`) | **`1,832,559 µm` (`1.83 m`)** | **`-19.5%`** |
| **TT 1.80V Grounded OpenSTA (`1.0× C_cc`) WNS / Fmax** ↑ | `-6.023 ns` / `62.4 MHz` | **`-0.831 ns` / `92.3 MHz`** | **`+47.9%` Fmax** |
| **TT 1.80V Grounded OpenSTA TNS** ↑ | `-1,590.0 ns` | **`-8.13 ns`** | **`-99.5%` TNS** |
| **TT 1.80V Coupled Miller-SI STA (`1 + k_SI`) WNS / Fmax** ↑ | `-7.673 ns` / `56.6 MHz` | **`-2.333 ns` / `81.1 MHz`** | **`+43.3%` Fmax** |
| **TT 1.80V Coupled Miller-SI STA TNS** ↑ | `-3,016.1 ns` | **`-186.65 ns`** | **`-93.8%` TNS** |
| **Hidden Crosstalk Delay Caught (`ΔSI`)** | `-1.650 ns` | **`-1.502 ns`** | `0` `STA-1653` warnings |
| **SS 1.40V Coupled Miller-SI STA WNS / Fmax** ↑ | `-71.085 ns` / `12.3 MHz` | **`-40.484 ns` / `19.8 MHz`** | **`+60.6%` Fmax** |
| **FF 1.95V Coupled Miller-SI Hold WNS** ↑ | `+0.185 ns` (`0` viol) | **`+0.062 ns` (`0` viol)** | **`0` hold viol** |
| **TT 1.80V OpenSTA Total Power** ↓ | `143.0 mW` | **`87.6 mW`** | **`-38.7%`** |
| **TT 1.80V OpenSTA Seq + Clock Power** ↓ | `17.67 mW` (`11.1` + `6.57`) | **`3.88 mW` (`2.41` + `1.47`)** | **`-78.0%`** |
| **TT 1.80V OpenSTA Combinational Power** ↓ | `125.0 mW` | **`83.7 mW`** | **`-33.0%`** |

### Table 1B — Pre-Layout Synthesis (Zero-Wire Fanout-Buffered Schematic OpenSTA)

Archived in [`benchmarks/sky130hd/results/sky130_synthesis_prelayout.csv`](benchmarks/sky130hd/results/sky130_synthesis_prelayout.csv):

| Benchmark (`Target`) | Flow | Stdcells | Area (µm²) ↓ | Auto-ICGs | Depth ↓ | TT 1.80V WNS ↑ | TT 1.80V Fmax ↑ | SS 1.40V Fmax ↑ | TT Power: Total / Seq+Clk ↓ |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **Ibex RV32IMC** (`10 ns`) | Stock Yosys | `15,474` | `125,962` | `0` | `45` | `-11.86 ns` | `45.7 MHz` | `7.8 MHz` | `51.4 mW` / `10.6 mW` |
| | **OpenFusion** | **`14,857`** (`-4.0%`) | **`115,460`** (`-8.3%`) | **`73`** | `44` | **`+0.76 ns`** | **`108.3 MHz` (`2.37×`)** | **`26.2 MHz` (`3.36×`)** | **`44.1 mW` (`-14%`) / `2.67 mW` (`-75%`)** |
| **CV32E40P + FPU** (`15 ns`) | Stock Yosys | `54,771` | `407,915` | `2` | `112` | `-21.58 ns` | `27.3 MHz` | `5.7 MHz` | `10.7 mW` / `4.21 mW` |
| | **OpenFusion** | `63,107` | **`403,665`** (`-1.0%`) | **`141`** | **`76`** (`-32%`) | **`-6.23 ns`** | **`47.1 MHz` (`1.72×`)** | **`10.2 MHz` (`1.80×`)** | **`4.28 mW` (`-60%`) / `2.12 mW` (`-50%`)** |

---

## 2. Anonymized Mature 65 nm Bulk CMOS Reference (Normalized Timing & Power Only)

To verify that OpenFusion's PDK-agnostic algorithms generalize beyond SKY130HD, the same synthesis, CTS/CCD, in-place resynthesis, and Miller-SI ECO passes were evaluated on an anonymized mature 65 nm bulk CMOS node across the same two unmodified RISC-V cores (`Ibex RV32IMC` `14k` and `CV32E40P + IEEE-754 FPU` `50k`) under identical die floorplans, fixed pins, and SDCs.

Per [`RELEASE_SCOPE.md`](RELEASE_SCOPE.md), **only dimensionless normalized post-route coupled PEX RC+SI Fmax and vectorless TT power ratios (`Commercial Reference = 1.00×`)** and dimensionless correlation statistics are published here. All OpenFusion layouts passed `100%` post-route formal LEC and `0` hold violations.

### Table 2A — Same-Netlist P&R Comparison (Identical Commercial Pre-Layout Netlist → Post-Route Coupled PEX RC+SI)

| CPU *(Anonymized 65 nm)* | P&R Flow *(Identical Pre-Layout Netlist)* | Norm. WC Fmax *(vs. Ref)* ↑ | Norm. TT Power *(vs. Ref)* ↓ |
|---|---|---:|---:|
| **Ibex RV32IMC** (`14k` cells) | **Commercial P&R** *(Ref)* | `1.00×` | **`1.00×`** |
| | Stock OpenROAD 26Q2 | `0.81×` | `1.85×` |
| | **OpenFusion P&R + Miller-SI ECO** | **`1.012×`** (`+25%` vs. Stock) | **`1.21×`** (`-34%` vs. Stock) |
| **CV32E40P + FPU** (`50k` cells) | **Commercial P&R** *(Ref)* | **`1.00×`** | **`1.00×`** |
| | Stock OpenROAD 26Q2 | `0.71×` | `2.01×` |
| | **OpenFusion P&R + Miller-SI ECO** | **`0.947×`** (`+33%` vs. Stock) | **`1.61×`** *(`1.37×` low-power mode; `-20% to -32%` vs. Stock)* |

### Table 2B — Full RTL-to-GDS Comparison (Unmodified Verilog RTL → Post-Route Coupled PEX RC+SI)

| CPU *(Anonymized 65 nm)* | Full RTL-to-GDS Flow | Norm. WC Fmax *(vs. Ref)* ↑ | Norm. TT Power *(vs. Ref)* ↓ |
|---|---|---:|---:|
| **Ibex RV32IMC** (`14k` cells) | **Commercial Flow** *(Ref)* | **`1.00×`** | **`1.00×`** |
| | Stock Pure-OSS *(Yosys + OpenROAD)* | `0.43×` | `7.10×` |
| | **OpenFusion Pure-OSS** | **`0.75×`** (`1.73×` vs. Stock) | **`1.74×`** (`-75.5%` vs. Stock) |
| **CV32E40P + FPU** (`50k` cells) | **Commercial Flow** *(Ref)* | **`1.00×`** | **`1.00×`** |
| | Stock Pure-OSS *(Yosys + OpenROAD)* | `0.28×` | `5.64×` |
| | **OpenFusion Pure-OSS** | **`0.51×`** (`1.80×` vs. Stock) | **`2.09×`** (`-63.0%` vs. Stock) |

### Table 2C — Out-of-Sample Pure-OSS PEX (`OpenRCX`) & `OpenFusion-STA` (`1 ± k_SI`) Correlation

Calibrated **once** on `Ibex` (`14.3k` nets) and evaluated **100% out-of-sample** on `50k`-cell `CV32E40P` (`55.8k–73.2k` nets) with zero per-chip retuning:

| Validation Scope *(Anonymized 65 nm)* | Matched Nets | $C_{\mathrm{total}}$ Corr. ($r$) ↑ | $R_{\mathrm{total}}$ Corr. ($r$) ↑ | Miller-SI Error Reduction vs. Stock OpenSTA ↑ |
|---|---:|---:|---:|---:|
| **Ibex `14k`** *(Calibration)* | `14,344` | `0.987` | `0.997–0.9999` | **`16×` tighter (WC)** |
| **CV32E40P `50k`** *(Out-of-Sample, Same-Netlist P&R)* | `55,830` | **`0.987`** | **`0.997–0.9999`** | **`4.6×` tighter (WC) / `6.1×` (TT)** |
| **CV32E40P `50k`** *(Out-of-Sample, Full RTL-to-GDS)* | `73,184` | **`0.991`** | **`0.997`** | **`2.5×` tighter (WC)** |

---

## 3. Formal Equivalence & Automated Verification

- **4/4 Yosys SAT Formal Proofs (`make verify-sat`)**:
  1. `SAT_PROOF_HOIST_CSA_KS32`: Conditional arithmetic hoist + width-subsumed CSE + 32-bit Kogge-Stone parallel-prefix adder (`0` counterexamples).
  2. `SAT_PROOF_BOOTH4_DADDA_MAC`: Signed & unsigned Modified Radix-4 Booth + Dadda CSA bit-heap (`0` counterexamples).
  3. `SAT_PROOF_AUTO_ICG_SEQ`: Sequential `clk2fflogic` equivalence of `yosys_auto_icg.py` gated register banks (`0` counterexamples).
  4. `SAT_PROOF_FMA_SHIFT_COMPOUND`: Shift-transparent FMA `(A×B)<<2 + addend + ci` + parallel late-complement `-sum` and standalone `|A ± B|` (`0` counterexamples).
- **Automated Release Suite (`make test`)**: Verifies static NDA/EULA/DRC hygiene across both working tree and full git commit history (`0` hits), Python syntax across all scripts, 19-file PDK-agnostic OpenROAD 26Q2 patch manifest, PDK-agnostic Tcl library modules (`of_multitier_ndr.tcl`, `of_crit_clone.tcl`, `of_postroute_eco.tcl`), synthetic canonical `*CAP` Miller-SI math, and local markdown link integrity.
