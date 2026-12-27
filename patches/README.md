# OpenROAD 26Q2 OpenFusion C++ Extensions (PDK-Agnostic, BSD-3-Clause)

[`openroad_26q2_openfusion.patch`](openroad_26q2_openfusion.patch) targets upstream OpenROAD commit `08f67ee5ecd14db5a42be8c610bbfd1ccf079299` (26Q2, `12` files, `+2,742 / -15` lines). License: [`patches/LICENSE`](LICENSE) (BSD-3-Clause, matching upstream OpenROAD).

> **Bit-Identical Default-Off Guarantee**: Every optimization is gated behind an `OF_*` environment variable defaulting to `0` (disabled). Running the patched binary without `OF_*` variables produces bit-identical output to stock OpenROAD (aside from two strict upstream bug fixes in `EstimateParasitics` and `drt::io::Writer` partial-NDR null-safety).

## Included Extensions & Upstream Fixes

| Module | Feature / Fix | Key `OF_*` Env Flags |
|---|---|---|
| **`src/gpl`** | **ICG-to-Sink Co-Attraction** — dead-zoned inward force keeping integrated clock gates near their gated flip-flop banks during Nesterov placement. | `OF_GPL_ICG_WEIGHT`, `OF_GPL_ICG_DEADZONE_UM`, `OF_GPL_ICG_SUBSTR` |
| **`src/gpl`** | **Virtual-Only Timing-Driven Placement** — disables physical buffer/resize commits during high-overflow coarse placement (`overflow > threshold`) while preserving full virtual timing gradients, cutting placement cell bloat. | `OF_GPL_KEEP_RESIZE_OVERFLOW` (`0.0` = virtual-only) |
| **`src/cts`** | **Deadband Structural Clock-Skew Balancing** — caps unnecessary H-tree jitter padding while allowing bounded `delaybuf` insertion to cure large (`> deadband`) ungated-vs-ICG clock latency skews, slashing downstream hold-buffer bloat. | `OF_CTS_MAX_DELAYBUF_PAD`, `OF_CTS_SKEW_DEADBAND_NS`, `OF_CTS_SKIP_DELAYBUF_PAD` |
| **`src/cts`** | **Bottom-Up Slew-Targeted Clock/ICG Downsizing** — replaces oversized leaf clock buffers and ICGs with the smallest Liberty-verified equivalent cell meeting `slew <= max_slew_ps` under coupled wire-cap margin. | `OF_CTS_DOWNSIZE_CLK`, `OF_CTS_CLKBUF_LIST`, `OF_CTS_MAX_SLEW_PS`, `OF_CTS_CAP_MULT` |
| **`src/cts`** | **Bounded Useful-Skew CCD + Leaf Sub-Domains + 4-Pass TNS Relaxation** — inserts bounded delay buffers on critical capture branches with shared-tree hoisting, optional splitting of large post-ICG subtrees into leaf `clkbuf` sub-domains, and 4-pass TNS-weighted relaxation. | `OF_CTS_USEFUL_SKEW`, `OF_CTS_CCD_LEAF_SUBDOMAINS`, `OF_CTS_CCD_TNS_PASS`, `OF_CTS_CCD_MAX_BUFS`, `OF_CTS_CCD_BUF`, `OF_CTS_CCD_MAX_SHIFT`, `OF_CTS_CCD_HOLD_BORROW`, `OF_CTS_CCD_STAGE_NS` |
| **`src/rsz`** | **In-Place Physical-Aware Boolean Cut & Inverter-Phase Rewriter** — uses OpenSTA `sta::FuncExpr` truth-table indexing (`1–4` inputs, PDK-agnostic) to collapse single-fanout combinational cuts and absorb redundant inverters in-place with strict drive-strength, stack-height, off-critical slack guards, and mathematical equivalence self-verification before every netlist edit. | `OF_RSZ_BOOL_REMAP`, `OF_RSZ_BOOL_REMAP_MIN_SLACK_NS`, `OF_RSZ_BOOL_REMAP_HOLD_NS`, `OF_RSZ_BOOL_REMAP_PASSES` |
| **`src/rsz`** | **Guarded Directional-NLDM Batched Buffer Condensation & All-Cone Power Recovery** — removes redundant buffers (including hold-safe redundant buffers) using directional NLDM delay checks + cone-disjoint batched binary-search rollback (`24` buffers per `findRequireds()`), plus safe all-cone off-critical downsizing. | `OF_RSZ_CONE_POWER_RECOVERY`, `OF_RSZ_CONDENSE_BUFS`, `OF_RSZ_CONDENSE_MAX_HPWL_UM`, `OF_RSZ_CONDENSE_HOLD_NS`, `OF_RSZ_D0_ENABLE`, `OF_RSZ_D0_MAX_CAP_FF`, `OF_RSZ_MIN_DRIVE_SUBSTR`, `OF_RSZ_DS_SLACK_NS` |
| **`src/grt`** | **Critical / Miller-SI Victim Upper-Layer Elevation** — elevates caller-specified critical crosstalk-victim nets onto upper metal layers (`min_layer`, default `4`) inside `GlobalRouter::getNetLayerRange` to escape congested lower-layer lateral coupling without touching lower-layer pin escape. | `OF_GRT_ELEVATE_NETS_FILE`, `OF_GRT_ELEVATE_MIN_LAYER` |
| **`src/drt/io`** | **Surgical Incremental ECO Wire Preservation + Partial-NDR Writer Null-Safety Fix** — preserves existing routed wires outside a caller-supplied dirty-net + spatial-halo list during post-route ECO detailed routing, and fixes an upstream `Writer::updateDbConn` null-pointer dereference when a net carries an upper-layer-only `NonDefaultRule`. | `OF_DRT_ECO_INCR`, `OF_DRT_ECO_HALO_NETS_FILE` |
| **`src/est`** | **Upstream `EST-0104` Bug Fix** — clears `parasitics_invalid_` in `EstimateParasitics::estimateGlobalRouteRC` (matching `estimateWireParasitics`) so post-`swapMaster` global-route parasitic estimation does not throw spurious state errors. | *(always-on bug fix)* |

## Building from Upstream OpenROAD

```bash
git clone https://github.com/The-OpenROAD-Project/OpenROAD.git openroad_of
cd openroad_of
git checkout 08f67ee5ecd14db5a42be8c610bbfd1ccf079299
git apply /path/to/openfusion/patches/openroad_26q2_openfusion.patch
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j$(nproc)
```

## Example Activation (SKY130HD)

```bash
export OF_GPL_ICG_WEIGHT=0.60
export OF_GPL_ICG_DEADZONE_UM=14.0
export OF_GPL_KEEP_RESIZE_OVERFLOW=0.0
export OF_CTS_MAX_DELAYBUF_PAD=6
export OF_CTS_SKEW_DEADBAND_NS=0.16
export OF_CTS_DOWNSIZE_CLK=1
export OF_CTS_CLKBUF_LIST="sky130_fd_sc_hd__clkbuf_1,sky130_fd_sc_hd__clkbuf_2,sky130_fd_sc_hd__clkbuf_4,sky130_fd_sc_hd__clkbuf_8,sky130_fd_sc_hd__clkbuf_16"
export OF_CTS_CCD_BUF="sky130_fd_sc_hd__clkbuf_4"
export OF_CTS_MAX_SLEW_PS=120
export OF_CTS_CAP_MULT=1.45
export OF_CTS_USEFUL_SKEW=1
export OF_CTS_CCD_LEAF_SUBDOMAINS=1
export OF_CTS_CCD_TNS_PASS=1
export OF_CTS_CCD_MAX_BUFS=32
export OF_RSZ_CONE_POWER_RECOVERY=1
export OF_RSZ_BOOL_REMAP=1
export OF_RSZ_CONDENSE_BUFS=1
```
