---
name: openfusion-pnr
description: "Surgical PDK-agnostic engineering playbook for closing timing, clock power, and crosstalk-SI on Yosys + OpenROAD 26Q2 using OpenFusion."
---

# OpenFusion RTL-to-GDS Operating Manual

**Keep RTL unchanged. Measure post-route coupled PEX RC + SI before claiming a win. Never keep an ECO that regresses SI timing or LEC.**

---

## 1. Synthesis Triage (`openfusion/synth/`)

1. **Always run arithmetic hoisting BEFORE `alumacc` and CSA/FMA fusion AFTER `alumacc; share; opt`**:
   - Order: `yosys_arith_hoist.py` -> `alumacc; share; opt` -> `yosys_csa_macc.py --generic --map-mul` -> `techmap -map +/techmap.v -map sky130_lcu_ks.v`.
   - **Never emit hard-mapped PDK compressor cells (`--generic` off) into deep FMA cones before ABC**: hard cells create opaque arrival-time walls (`arrival = 0`, `req = +inf`) that blind ABC's delay/sizing optimizer across surrounding barrel-shifters, LZCs, and rounders. Always prefer `--generic` (`$_XOR_`/`$_AND_`/`$_OR_`) so ABC optimizes the full continuous cone.
2. **Run `yosys_auto_icg.py` + `clean_dead_icg.py` before final netlist export**:
   - After ABC constant propagation, enable pins can collapse to `1'b0`. Uncleaned dead ICGs cause TritonCTS to insert long dummy delay chains on unreachable branches. Always run `clean_dead_icg.py` right after `abc; opt_clean`.
3. **Never disable minimum-drive cells blindly — guard them by net capacitance & fanout**:
   - Banning minimum-drive combinational cells during *initial synthesis* avoids weak drivers on long wires, while allowing them *post-GRT* strictly on short (`<= 9 fF`), low-fanout (`<= 2`), high-slack nets (`OF_RSZ_D0_ENABLE=1`) recovers power without slew blowup.
4. **Verify every synthesis change formally**:
   - Run `make verify-sat` (4/4 Yosys SAT proofs, ~20 s) after modifying any Python synthesis pass.

---

## 2. Physical P&R & CTS Triage (`patches/` + `openfusion/pnr/`)

### A. Placement Cell / Wirelength Bloat
- Enable **virtual-only high-overflow timing placement** (`OF_GPL_KEEP_RESIZE_OVERFLOW=0.0`) so `gpl` retains full timing gradients without committing thousands of premature buffers before cell neighborhoods converge.
- Enable **dead-zoned ICG-to-sink attraction** (`OF_GPL_ICG_WEIGHT=0.60`, `OF_GPL_ICG_DEADZONE_UM=14.0`) so clock gates co-locate with their flip-flop banks without clumping unrelated logic.
- Always run `odb_openfusion.tcl`'s serial-buffer cleanup after `repair_design` / `repair_timing` to strip runaway repeater chains.

### B. Clock Power Bloat, Ungated-vs-ICG Skew & Architectural ICG Subtree Skew
- Never leave HTreeBuilder's worst-case max-drive buffers on tiny leaf clusters. Enable `OF_CTS_DOWNSIZE_CLK=1` with coupled cap margin (`OF_CTS_CAP_MULT=1.45`) and explicit Liberty cell ladders (`OF_CTS_CLKBUF_LIST`).
- **Cure structural ungated-vs-ICG skew without H-tree jitter bloat (`T2.0`)**: Instead of disabling all delay padding (`OF_CTS_SKIP_DELAYBUF_PAD=1`), set `OF_CTS_MAX_DELAYBUF_PAD=6` and `OF_CTS_SKEW_DEADBAND_NS=0.16` so `LatencyBalancer` leaves `<160 ps` jitter untouched while padding `>500 ps` ungated-vs-ICG skews with a handful of clock buffers — slashing downstream data-path hold buffers by `91–95%`.
- On large cores with monolithic subsystem ICGs (e.g., an FPU-wide clock gate driving 500+ FFs), set **both** `OF_CTS_CCD_LEAF_SUBDOMAINS=1` and `OF_CTS_CCD_TNS_PASS=1` so useful-skew CCD splits post-ICG CTS subtrees into leaf `clkbuf` domains instead of collapsing them into a single unshiftable self-loop.
- Protect clock-tree buffers and nets with `setDoNotTouch` immediately after CTS so downstream `repair_design` cannot corrupt clock branches with data buffers.

### C. In-Place Boolean Cut Compaction & Batched Buffer Condensation (`T2.1` + `T2.2`)
- Enable `OF_RSZ_BOOL_REMAP=1` and `OF_RSZ_CONDENSE_BUFS=1` alongside `OF_RSZ_CONE_POWER_RECOVERY=1` during `repair_timing -recover_power`:
  - `OF_RSZ_BOOL_REMAP=1` collapses `1–4`-input off-critical cuts (`slack >= 0.30 ns`, 4-input only for `slack >= 0.85 ns`) and absorbs single-fanout inverters in-place with drive-strength preservation and exact truth-table self-verification before every netlist mutation.
  - `OF_RSZ_CONDENSE_BUFS=1` strips redundant buffers in cone-disjoint 24-buffer batches with directional NLDM delay checks and automatic binary-search rollback on WNS/hold/slew regression.

### D. Multi-Tier `1W` Spacing NDR & Upper-Layer Elevation (`of_multitier_ndr.tcl`)
- **Never apply `4S/5S` ultra-wide spacing on congested lower routing layers (`L1–L3`)** (causes multi-hour detailed-route stubborn-tile stalls). Instead, use `openfusion/pnr/of_multitier_ndr.tcl` to cap `5S` to top layers (`>= L5`, ~25 long high-SI victims), `4S/3S` to mid-upper layers (`>= L4`), and `2S` to `>= L3`, keeping standard `1W` wire width across all tiers.

### E. Live-SPEF Critical Sizer, Exact Pin-Swap, Spatial Driver Cloning & Post-Route CCD
- On routed designs with live Miller-SI SPEFs loaded, enable `OF_RSZ_PRESERVE_SPEF=1` with `OF_RSZ_CRIT_SIZER_SPEF=1`, `OF_RSZ_PIN_SWAP=1`, and `OF_RSZ_CRIT_DEBUFFER=1` (or pass `ECO_CRIT_SIZER_SPEF=1 ECO_PIN_SWAP=1 ECO_CLONE_DRIVERS=1` to `of_postroute_eco.tcl`) to size/permute/clone critical cones directly on real coupled RC without losing SPEF annotations.
- When running post-route useful-skew CCD (`of_run_postroute_ccd`), set `OF_CTS_CCD_EXACT_GRAPH=1` and `OF_CTS_CCD_PRESERVE_SPEF=1` so skew balancing operates on exact post-route timing arcs.

---

## 3. Coupled PEX, Miller-SI STA & Post-Route ECO Triage (`openfusion/sta_pex/` + `openfusion/pnr/`)

1. **Always extract coupled SPEF (`-coupling_threshold 0.1`) and run Miller-SI (`of_pex_sta.tcl`)**:
   - Stock OpenSTA grounds coupling caps at `1.0×`, masking `200–1,500 ps` of real crosstalk delay.
   - `of_si_miller.py` reads canonical-order `*CAP` pairs and attaches victim ground-cap corrections strictly to the victim's own `*CONN` node (`0` `STA-1653/1655` warnings).
2. **Mask primary I/O during R2R ECO (`ECO_FOCUS_R2R=1`)**:
   - Leaving unconstrained or loose primary I/O paths unmasked causes `repair_timing` to waste buffer/sizing budget on I/O pads while starving reg-to-reg critical cones.
3. **Avoid full-chip reroute timing loss (`ECO_INCR_ROUTE=1`, `ECO_HALO_UM=2.5`)**:
   - Full signal-wire rip-up after post-route ECO perturbs neighbor crosstalk and throws away `50–120 ps`. With the OpenFusion C++ patch, `ECO_INCR_ROUTE=1` strips and reroutes only dirty nets plus a `2.5 µm` spatial halo (`OF_DRT_ECO_INCR=1`), keeping neighbor crosstalk intact.
4. **Enforce the Fresh-PEX Rollback Guard**:
   - `run_postroute_eco.sh` always re-extracts fresh `OpenRCX` coupled SPEF + `OpenFusion-STA` after ECO routing and rolls back automatically if coupled SI timing regresses.

---

## 4. Six Failure Modes to Avoid

1. **Claiming pre-layout schematic speedups as post-route gains**: Always label pre-layout schematic and post-route coupled PEX RC+SI separately.
2. **Global unguided ABC restructuring (`&sopb`) without placement feedback**: Can blow up wirelength `2.5×` and wreck post-route timing.
3. **Overwriting a live OpenROAD ELF binary while batch jobs have it mmap'd over NFS**: Causes `SIGBUS` (exit 135) — always write versioned binary paths.
4. **Skipping `dbModNet` cleanup / port-name collision checks before `write_verilog`**: Top-level output port buffering can collide with internal net names and cause open nets / LEC mismatches (`of_portfix_and_clean` prevents this).
5. **Downsizing off-critical cells without a strict slew floor**: A single `>0.5 ns` transition on a high-fanout side path can turn a slack-rich path into the new WNS critical path.
6. **Over-loosening hold borrowing in CCD**: Keep `OF_CTS_CCD_HOLD_BORROW <= 0.06` ns on tight nodes so hold repair never requires bulky post-CTS delay chains.
