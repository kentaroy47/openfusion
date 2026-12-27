#!/usr/bin/env python3
"""
yosys_auto_icg.py — Pure-OSS Automatic Integrated Clock-Gating (ICG) Pass
for Yosys RTLIL JSON (default target: Apache-2.0 SKY130HD `dlclkp_*`,
configurable via `--icg-cell` for any standard-cell PDK).

Operates on Yosys JSON after `opt_dff` (when enabled flip-flops appear as
`$_DFFE_PP_`, `$_DFFE_PN_`, `$_DFFE_PN0P_`, `$_DFFE_PN1P_`, `$_DFFE_PP0P_`, `$_DFFE_PP1P_`,
`$_DFFE_PN0N_`, `$_DFFE_PN1N_`, `$_DFFE_PP0N_`, `$_DFFE_PP1N_`) and BEFORE `dfflibmap`.

For every (CLK, EN, polarity) flip-flop bank with >= min_bits positive-edge FFs:
  1. Splits large banks into balanced chunks of <= max_fanout (default 32) FFs per ICG.
  2. Instantiates glitch-free latch-based SKY130HD ICG:
       sky130_fd_sc_hd__dlclkp_2(.CLK(clk), .GATE(en_hi), .GCLK(gclk))
  3. Replaces each `$_DFFE_*` cell with the matching non-enabled `$_DFF_*` cell
     clocked by `gclk`, eliminating feedback MUX2 cells and cutting clock-network power.
"""
import argparse
import json
from collections import defaultdict


DFFE_TO_DFF = {
    "$_DFFE_PP_":   ("$_DFF_P_",   True),
    "$_DFFE_PN_":   ("$_DFF_P_",   False),
    "$_DFFE_PP0P_": ("$_DFF_PP0_", True),
    "$_DFFE_PP0N_": ("$_DFF_PP0_", False),
    "$_DFFE_PP1P_": ("$_DFF_PP1_", True),
    "$_DFFE_PP1N_": ("$_DFF_PP1_", False),
    "$_DFFE_PN0P_": ("$_DFF_PN0_", True),
    "$_DFFE_PN0N_": ("$_DFF_PN0_", False),
    "$_DFFE_PN1P_": ("$_DFF_PN1_", True),
    "$_DFFE_PN1N_": ("$_DFF_PN1_", False),
}


def pick_icg_cell(fanout: int, fixed_cell: str = "") -> str:
    if fixed_cell:
        return fixed_cell
    if fanout <= 8:
        return "sky130_fd_sc_hd__dlclkp_1"
    if fanout <= 20:
        return "sky130_fd_sc_hd__dlclkp_2"
    return "sky130_fd_sc_hd__dlclkp_4"


def next_free_bit(mod: dict) -> int:
    max_b = 1
    for net in mod.get("netnames", {}).values():
        for b in net.get("bits", []):
            if isinstance(b, int) and b > max_b:
                max_b = b
    for cell in mod.get("cells", {}).values():
        for bits in cell.get("connections", {}).values():
            for b in bits:
                if isinstance(b, int) and b > max_b:
                    max_b = b
    for port in mod.get("ports", {}).values():
        for b in port.get("bits", []):
            if isinstance(b, int) and b > max_b:
                max_b = b
    return max_b + 1


def apply_auto_icg_module(
    mod: dict, mname: str, min_bits: int = 4, max_fanout: int = 32, fixed_cell: str = ""
) -> tuple:
    cells = mod.get("cells", {})
    netnames = mod.setdefault("netnames", {})
    if not cells:
        return 0, 0, {}

    groups = defaultdict(list)
    for cname, c in cells.items():
        ctype = c["type"]
        if ctype not in DFFE_TO_DFF:
            continue
        conns = c["connections"]
        clk_bits = conns.get("C", [])
        en_bits = conns.get("E", [])
        if len(clk_bits) != 1 or len(en_bits) != 1:
            continue
        clk_b = clk_bits[0]
        en_b = en_bits[0]
        if not isinstance(clk_b, int) or not isinstance(en_b, int):
            continue
        _, en_pos = DFFE_TO_DFF[ctype]
        groups[(clk_b, en_b, en_pos)].append(cname)

    if not groups:
        return 0, 0, {}

    alloc_bit = next_free_bit(mod)
    inv_en_cache = {}
    icg_count = 0
    gated_ffs = 0
    icg_hist = defaultdict(int)

    ordered = sorted(groups.items(), key=lambda kv: (-len(kv[1]), kv[0]))
    for (clk_b, en_b, en_pos), cnames in ordered:
        if len(cnames) < min_bits:
            continue
        cnames_sorted = sorted(cnames)

        if en_pos:
            en_hi_b = en_b
        else:
            if en_b not in inv_en_cache:
                en_hi_b = alloc_bit
                alloc_bit += 1
                inv_name = f"$of_icg_inv_{icg_count}_{en_b}"
                net_name = f"of_icg_en_hi_{en_b}"
                netnames[net_name] = {"hide_name": 0, "bits": [en_hi_b], "attributes": {}}
                cells[inv_name] = {
                    "hide_name": 0,
                    "type": "$_NOT_",
                    "parameters": {},
                    "attributes": {},
                    "port_directions": {"A": "input", "Y": "output"},
                    "connections": {"A": [en_b], "Y": [en_hi_b]},
                }
                inv_en_cache[en_b] = en_hi_b
            en_hi_b = inv_en_cache[en_b]

        n_total = len(cnames_sorted)
        n_chunks = (n_total + max_fanout - 1) // max_fanout
        base_sz = n_total // n_chunks
        rem = n_total % n_chunks
        idx = 0
        for ch in range(n_chunks):
            sz = base_sz + (1 if ch < rem else 0)
            chunk = cnames_sorted[idx : idx + sz]
            idx += sz

            gclk_b = alloc_bit
            alloc_bit += 1
            icg_idx = icg_count
            icg_count += 1
            icg_master = pick_icg_cell(len(chunk), fixed_cell=fixed_cell)
            icg_hist[icg_master] += 1

            gclk_net = f"of_gclk_{icg_idx}"
            icg_inst = f"of_icg_{icg_idx}"
            netnames[gclk_net] = {"hide_name": 0, "bits": [gclk_b], "attributes": {}}
            cells[icg_inst] = {
                "hide_name": 0,
                "type": icg_master,
                "parameters": {},
                "attributes": {"keep": "00000000000000000000000000000001"},
                "port_directions": {
                    "CLK": "input",
                    "GATE": "input",
                    "GCLK": "output",
                },
                "connections": {
                    "CLK": [clk_b],
                    "GATE": [en_hi_b],
                    "GCLK": [gclk_b],
                },
            }

            for cname in chunk:
                c = cells[cname]
                new_type, _ = DFFE_TO_DFF[c["type"]]
                c["type"] = new_type
                c["connections"]["C"] = [gclk_b]
                c["connections"].pop("E", None)
                if "port_directions" in c:
                    c["port_directions"].pop("E", None)
                gated_ffs += 1

    return icg_count, gated_ffs, dict(icg_hist)


def apply_auto_icg(
    data: dict, top: str, min_bits: int = 4, max_fanout: int = 32,
    all_modules: bool = False, fixed_cell: str = ""
) -> dict:
    mods = data.get("modules", {})
    targets = list(mods.keys()) if all_modules else [top]
    tot_icgs = 0
    tot_ffs = 0
    tot_hist = defaultdict(int)
    for mname in targets:
        if mname not in mods:
            raise KeyError(f"Module '{mname}' not found in JSON (available: {list(mods.keys())[:10]})")
        mod = mods[mname]
        if mod.get("attributes", {}).get("blackbox") == "0000000000000001":
            continue
        ic, gf, hist = apply_auto_icg_module(
            mod, mname, min_bits=min_bits, max_fanout=max_fanout, fixed_cell=fixed_cell
        )
        tot_icgs += ic
        tot_ffs += gf
        for k, v in hist.items():
            tot_hist[k] += v
    print(
        f"OF_AUTO_ICG: scope={'ALL' if all_modules else top} min_bits={min_bits} max_fanout={max_fanout} "
        f"inserted_icgs={tot_icgs} gated_ffs={tot_ffs} cells={dict(sorted(tot_hist.items()))}"
    )
    return data


def main() -> None:
    ap = argparse.ArgumentParser(description="SKY130HD Pure-OSS Yosys RTLIL Automatic Clock-Gating Pass")
    ap.add_argument("--in-json", required=True)
    ap.add_argument("--out-json", required=True)
    ap.add_argument("--top", required=True)
    ap.add_argument("--all-modules", action="store_true")
    ap.add_argument("--min-bits", type=int, default=4)
    ap.add_argument("--max-fanout", type=int, default=32)
    ap.add_argument("--icg-cell", default="sky130_fd_sc_hd__dlclkp_2",
                    help="Fixed SKY130HD ICG cell (empty = auto-size dlclkp_1/2/4 by fanout)")
    args = ap.parse_args()

    with open(args.in_json) as f:
        data = json.load(f)
    out = apply_auto_icg(
        data, args.top, min_bits=args.min_bits, max_fanout=args.max_fanout,
        all_modules=args.all_modules, fixed_cell=args.icg_cell
    )
    with open(args.out_json, "w") as f:
        json.dump(out, f)


if __name__ == "__main__":
    main()
