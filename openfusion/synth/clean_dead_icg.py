#!/usr/bin/env python3
"""
clean_dead_icg.py — Pure-OSS Post-ABC Dead-ICG Sweeper for Yosys RTLIL JSON.

Scans post-ABC RTLIL JSON (before hilomap / write_verilog):
  1. Finds every `sky130_fd_sc_hd__dlclkp_*` cell with `GATE = 0` (or
     `sky130_fd_sc_hd__sdlclkp_*` with both `GATE = 0` and `SCE = 0`).
  2. Verifies every fanout cell on its `GCLK` net is an async-clear-to-0 flip-flop
     (`sky130_fd_sc_hd__dfrtp_*` or `sky130_fd_sc_hd__dfrbp_*`, whose reset state
     is 0 and which can never receive a rising clock edge when `GCLK` is stuck 0).
  3. Removes the dead ICG and its stuck-at-0 FFs, replacing each FF's `Q` bit
     with `"0"` (and `Q_N` with `"1"` if present), preventing dead zero-delay
     clock branches during CTS.
"""
import argparse
import json


def is_const_zero(bit, zero_bits: set) -> bool:
    return bit == "0" or bit in zero_bits


def sweep_module(mod: dict, mname: str) -> tuple:
    cells = mod.get("cells", {})
    if not cells:
        return 0, 0

    zero_bits = set()
    changed = True
    while changed:
        changed = False
        for c in cells.values():
            ctype = c.get("type", "")
            conns = c.get("connections", {})
            if ctype == "sky130_fd_sc_hd__conb_1":
                for b in conns.get("LO", []):
                    if isinstance(b, int) and b not in zero_bits:
                        zero_bits.add(b)
                        changed = True
            elif ctype.startswith("sky130_fd_sc_hd__buf_") or ctype.startswith("sky130_fd_sc_hd__clkbuf_"):
                ib = conns.get("A", [])
                xb = conns.get("X", [])
                if len(ib) == 1 and len(xb) == 1 and is_const_zero(ib[0], zero_bits):
                    if isinstance(xb[0], int) and xb[0] not in zero_bits:
                        zero_bits.add(xb[0])
                        changed = True

    dead_icgs = []
    for cname, c in list(cells.items()):
        ctype = c.get("type", "")
        conns = c.get("connections", {})
        if ctype.startswith("sky130_fd_sc_hd__dlclkp_"):
            gb = conns.get("GATE", [])
            qb = conns.get("GCLK", [])
            if len(gb) == 1 and len(qb) == 1 and is_const_zero(gb[0], zero_bits):
                dead_icgs.append((cname, qb[0]))
        elif ctype.startswith("sky130_fd_sc_hd__sdlclkp_"):
            gb = conns.get("GATE", [])
            sb = conns.get("SCE", [])
            qb = conns.get("GCLK", [])
            if (
                len(gb) == 1 and len(sb) == 1 and len(qb) == 1
                and is_const_zero(gb[0], zero_bits)
                and is_const_zero(sb[0], zero_bits)
            ):
                dead_icgs.append((cname, qb[0]))

    if not dead_icgs:
        return 0, 0

    removed_icgs = 0
    removed_ffs = 0
    bit_replace = {}

    for icg_name, gclk_bit in dead_icgs:
        consumers = []
        safe = True
        for cname, c in cells.items():
            if cname == icg_name:
                continue
            conns = c.get("connections", {})
            uses_gclk = False
            for pname, bits in conns.items():
                if gclk_bit in bits:
                    uses_gclk = True
                    if pname != "CLK":
                        safe = False
            if uses_gclk:
                ctype = c.get("type", "")
                if not (
                    ctype.startswith("sky130_fd_sc_hd__dfrtp_")
                    or ctype.startswith("sky130_fd_sc_hd__dfrbp_")
                ):
                    safe = False
                consumers.append(cname)

        if not safe:
            print(f"OF_DEAD_ICG SKIP {mname}.{icg_name}: non-dfrtp/dfrbp consumer found")
            continue

        del cells[icg_name]
        removed_icgs += 1
        bit_replace[gclk_bit] = "0"
        for ffname in consumers:
            fc = cells.pop(ffname)
            fconns = fc.get("connections", {})
            for b in fconns.get("Q", []):
                if isinstance(b, int):
                    bit_replace[b] = "0"
            for b in fconns.get("Q_N", []):
                if isinstance(b, int):
                    bit_replace[b] = "1"
            removed_ffs += 1
        print(
            f"OF_DEAD_ICG SWEPT {mname}.{icg_name}: removed 1 dead ICG (GATE=0) "
            f"+ {len(consumers)} stuck-0 reset FFs"
        )

    if bit_replace:
        for c in cells.values():
            conns = c.get("connections", {})
            for pname, bits in conns.items():
                conns[pname] = [bit_replace.get(b, b) for b in bits]
        for p in mod.get("ports", {}).values():
            if p.get("direction") == "output":
                p["bits"] = [bit_replace.get(b, b) for b in p.get("bits", [])]

    return removed_icgs, removed_ffs


def main() -> None:
    ap = argparse.ArgumentParser(description="SKY130HD Post-ABC Dead-ICG Sweeper")
    ap.add_argument("--in-json", required=True)
    ap.add_argument("--out-json", required=True)
    args = ap.parse_args()

    with open(args.in_json) as f:
        data = json.load(f)

    tot_icgs = 0
    tot_ffs = 0
    for mname, mod in data.get("modules", {}).items():
        if mod.get("attributes", {}).get("blackbox") == "0000000000000001":
            continue
        ri, rf = sweep_module(mod, mname)
        tot_icgs += ri
        tot_ffs += rf

    print(f"OF_DEAD_ICG_SUMMARY removed_icgs={tot_icgs} removed_ffs={tot_ffs}")
    with open(args.out_json, "w") as f:
        json.dump(data, f)


if __name__ == "__main__":
    main()
