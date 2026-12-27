#!/usr/bin/env python3
"""
yosys_arith_hoist.py — PDK-Agnostic Word-Level Arithmetic Normalization Pass for Yosys RTLIL JSON.

Runs BEFORE `alumacc` (after `proc; flatten; opt_expr; opt_clean; opt; wreduce; peepopt; opt_clean`):
  1. Conditional Add/Sub Hoisting (fixed-point):
       $mux(S, X, $add(X, Z)) -> $add(X, $mux(S, 0, Z))
       $mux(S, $add(X, Z), X) -> $add(X, $mux(S, Z, 0))
       $mux(S, X, $sub(X, Z)) -> $sub(X, $mux(S, 0, Z))
       $mux(S, $sub(X, Z), X) -> $sub(X, $mux(S, Z, 0))
     Allows Yosys `alumacc` to fuse conditional reduction loops into a single
     multi-operand `$macc` cell instead of chained carry-propagate adders.
  2. Width-Subsumed Unsigned `$add` CSE:
     When two unsigned `$add` cells compute the exact same `(A, B)` sum (ignoring
     leading constant `"0"` bits) at widths `W_small < W_big`, replaces `Y_small`
     with `Y_big[:W_small]`, eliminating redundant wide adders.

100% bit-exact, zero RTL changes, formally verifiable.
"""
import argparse
import json
from collections import defaultdict


def param_int(cell: dict, name: str, default: int = 0) -> int:
    v = cell.get("parameters", {}).get(name)
    if v is None:
        return default
    if isinstance(v, int):
        return v
    if isinstance(v, str) and v and set(v) <= {"0", "1"}:
        return int(v, 2)
    return default


def int_to_bin32(val: int) -> str:
    return format(val & 0xFFFFFFFF, "032b")


def strip_zero_msb(bits: list) -> tuple:
    end = len(bits)
    while end > 0 and bits[end - 1] == "0":
        end -= 1
    return tuple(bits[:end])


def next_free_bit(mod: dict) -> int:
    mx = 1
    for nm, net in mod.get("netnames", {}).items():
        if nm.startswith("$") and nm[1:].isdigit():
            mx = max(mx, int(nm[1:]))
        for b in net.get("bits", []):
            if isinstance(b, int) and b > mx:
                mx = b
    for cn, cell in mod.get("cells", {}).items():
        if cn.startswith("$") and cn[1:].isdigit():
            mx = max(mx, int(cn[1:]))
        for bs in cell.get("connections", {}).values():
            for b in bs:
                if isinstance(b, int) and b > mx:
                    mx = b
    for p in mod.get("ports", {}).values():
        for b in p.get("bits", []):
            if isinstance(b, int) and b > mx:
                mx = b
    return mx + 1000


def bits_match_ext(short_bits: list, long_bits: list, is_signed: bool) -> bool:
    """Check if `long_bits` equals `short_bits` zero- or sign-extended to len(long_bits)."""
    if len(short_bits) > len(long_bits):
        return False
    if long_bits[: len(short_bits)] != short_bits:
        return False
    if len(short_bits) == len(long_bits):
        return True
    ext_bit = short_bits[-1] if (is_signed and short_bits) else "0"
    return all(b == ext_bit for b in long_bits[len(short_bits) :])


def hoist_module(mod: dict, mname: str) -> tuple:
    cells = mod.get("cells", {})
    if not cells:
        return 0, 0

    alloc_bit = next_free_bit(mod)
    hoisted = 0
    cse_merged = 0
    uid = 0

    # --- Pass 1: Fixed-point conditional add/sub hoisting across $mux ---
    for _pass in range(64):
        drv_by_y = {}
        bit_uses = defaultdict(int)
        for p in mod.get("ports", {}).values():
            if p.get("direction") != "input":
                for b in p.get("bits", []):
                    if isinstance(b, int):
                        bit_uses[b] += 1
        for cn, c in cells.items():
            pdirs = c.get("port_directions", {})
            for pn, bs in c.get("connections", {}).items():
                if pdirs.get(pn) == "output":
                    if pn == "Y" and c["type"] in ("$add", "$sub"):
                        drv_by_y[tuple(bs)] = cn
                else:
                    for b in bs:
                        if isinstance(b, int):
                            bit_uses[b] += 1

        did_any = False
        for mcn in list(cells.keys()):
            mc = cells.get(mcn)
            if mc is None or mc["type"] != "$mux":
                continue
            mconns = mc["connections"]
            ma = mconns.get("A", [])
            mb = mconns.get("B", [])
            ms = mconns.get("S", [])
            my = mconns.get("Y", [])
            mw = len(my)
            if len(ms) != 1 or len(ma) != mw or len(mb) != mw or mw < 2:
                continue

            matched = None
            for branch_idx, (base_sig, arith_sig) in enumerate([(ma, mb), (mb, ma)]):
                acn = drv_by_y.get(tuple(arith_sig))
                if acn is None or acn not in cells:
                    continue
                ac = cells[acn]
                atype = ac["type"]
                if atype not in ("$add", "$sub"):
                    continue
                if any(bit_uses[b] > 1 for b in arith_sig if isinstance(b, int)):
                    continue
                a_sig = ac["connections"].get("A", [])
                b_sig = ac["connections"].get("B", [])
                a_signed = bool(param_int(ac, "A_SIGNED", 0))
                b_signed = bool(param_int(ac, "B_SIGNED", 0))
                if a_signed != b_signed:
                    continue

                z_sig = None
                if bits_match_ext(a_sig, base_sig, a_signed) or bits_match_ext(base_sig, a_sig, a_signed):
                    z_sig = b_sig
                    x_sig = base_sig
                elif atype == "$add" and (
                    bits_match_ext(b_sig, base_sig, b_signed) or bits_match_ext(base_sig, b_sig, b_signed)
                ):
                    z_sig = a_sig
                    x_sig = base_sig
                if z_sig is None or len(z_sig) == 0:
                    continue
                matched = (branch_idx, acn, atype, x_sig, z_sig, a_signed)
                break

            if matched is None:
                continue

            branch_idx, acn, atype, x_sig, z_sig, is_signed = matched
            zw = len(z_sig)
            zeros = ["0"] * zw
            masked_z = [alloc_bit + i for i in range(zw)]
            alloc_bit += zw
            uid += 1
            mod.setdefault("netnames", {})[f"$of_hoist_w_{uid}"] = {
                "hide_name": 1,
                "bits": masked_z,
                "attributes": {},
            }

            mux_name = f"$of_hoist_mux_{uid}"
            cells[mux_name] = {
                "hide_name": 1,
                "type": "$mux",
                "parameters": {"WIDTH": int_to_bin32(zw)},
                "attributes": {},
                "port_directions": {"A": "input", "B": "input", "S": "input", "Y": "output"},
                "connections": {
                    "A": zeros if branch_idx == 0 else list(z_sig),
                    "B": list(z_sig) if branch_idx == 0 else zeros,
                    "S": list(ms),
                    "Y": masked_z,
                },
            }
            add_name = f"$of_hoist_arith_{uid}"
            cells[add_name] = {
                "hide_name": 1,
                "type": atype,
                "parameters": {
                    "A_SIGNED": int_to_bin32(1 if is_signed else 0),
                    "A_WIDTH": int_to_bin32(len(x_sig)),
                    "B_SIGNED": int_to_bin32(1 if is_signed else 0),
                    "B_WIDTH": int_to_bin32(zw),
                    "Y_WIDTH": int_to_bin32(mw),
                },
                "attributes": {},
                "port_directions": {"A": "input", "B": "input", "Y": "output"},
                "connections": {
                    "A": list(x_sig),
                    "B": masked_z,
                    "Y": list(my),
                },
            }
            del cells[mcn]
            del cells[acn]
            hoisted += 1
            did_any = True

        if not did_any:
            break

    # --- Pass 2: Width-subsumed unsigned $add CSE ---
    add_groups = defaultdict(list)
    for cn, c in cells.items():
        if c["type"] != "$add":
            continue
        if param_int(c, "A_SIGNED", 0) or param_int(c, "B_SIGNED", 0):
            continue
        a_s = strip_zero_msb(c["connections"].get("A", []))
        b_s = strip_zero_msb(c["connections"].get("B", []))
        if not a_s or not b_s:
            continue
        ka = tuple((0, x) if isinstance(x, int) else (1, x) for x in a_s)
        kb = tuple((0, x) if isinstance(x, int) else (1, x) for x in b_s)
        key = (ka, kb) if ka <= kb else (kb, ka)
        yw = len(c["connections"].get("Y", []))
        add_groups[key].append((yw, cn))

    bit_replace = {}
    to_delete = []
    for key, entries in add_groups.items():
        if len(entries) < 2:
            continue
        entries.sort(key=lambda x: (-x[0], x[1]))
        w_big, cn_big = entries[0]
        y_big = cells[cn_big]["connections"]["Y"]
        for w_sm, cn_sm in entries[1:]:
            if w_sm > w_big:
                continue
            y_sm = cells[cn_sm]["connections"]["Y"]
            if not all(isinstance(b, int) for b in y_sm):
                continue
            if any(b in bit_replace for b in y_sm):
                continue
            big_in = set(cells[cn_big]["connections"]["A"]) | set(cells[cn_big]["connections"]["B"])
            if any(b in big_in for b in y_sm):
                continue
            for i in range(w_sm):
                bit_replace[y_sm[i]] = y_big[i]
            to_delete.append(cn_sm)
            cse_merged += 1

    if to_delete:
        for cn in to_delete:
            del cells[cn]

        def resolve(b):
            seen = set()
            while isinstance(b, int) and b in bit_replace and b not in seen:
                seen.add(b)
                b = bit_replace[b]
            return b

        for c in cells.values():
            pdirs = c.get("port_directions", {})
            for pn, bs in c.get("connections", {}).items():
                if pdirs.get(pn) != "output":
                    c["connections"][pn] = [resolve(b) for b in bs]
        for p in mod.get("ports", {}).values():
            if p.get("direction") != "input":
                p["bits"] = [resolve(b) for b in p.get("bits", [])]

    return hoisted, cse_merged


def main() -> None:
    ap = argparse.ArgumentParser(description="Word-level conditional add/sub hoist & unsigned add CSE for Yosys JSON")
    ap.add_argument("--in-json", required=True)
    ap.add_argument("--out-json", required=True)
    args = ap.parse_args()

    with open(args.in_json) as f:
        data = json.load(f)

    tot_h = 0
    tot_c = 0
    for mname, mod in data.get("modules", {}).items():
        if mod.get("attributes", {}).get("blackbox") == "0000000000000001":
            continue
        h, c = hoist_module(mod, mname)
        if h or c:
            print(f"OF_ARITH_HOIST {mname}: hoisted_mux_arith={h} cse_adds={c}")
        tot_h += h
        tot_c += c

    print(f"OF_ARITH_HOIST_SUMMARY total_hoisted={tot_h} total_cse={tot_c}")
    with open(args.out_json, "w") as f:
        json.dump(data, f)


if __name__ == "__main__":
    main()
