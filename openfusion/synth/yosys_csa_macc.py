#!/usr/bin/env python3
"""
yosys_csa_macc.py — Pure-OSS Datapath Arithmetic Fusion Pass for Yosys RTLIL JSON.

Runs right AFTER `alumacc; share; opt;` and BEFORE `techmap` / `abc`:
  Pass 1 (Late-Addend-Aware Shift-Transparent FMA / MACC -> ALU Fusion):
    Detects `(A * B) << shift + addend + ci` (such as IEEE-754 FMA datapaths
    where an intermediate multiplier product is left-shifted by a constant wire
    offset into a wide accumulator `$alu`) when the multiplier feeds ONLY that
    `$alu` with zero wrap-around ambiguity. Compresses the early-arriving
    Modified Radix-4 Booth partial products first down to 2 carry-save rows,
    then merges the late-arriving shifted addend in a single 3:2 FA stage —
    eliminating the entire intermediate carry-propagate adder.
  Pass 2 (Compound Late-Complement Parallel Prefix Adder):
    Detects `Y_neg = -Y_pos[0..W_n-1]` (`$alu` with A=0, B=Y_pos, BI=1, CI=1),
    both downstream of fused FMA trees and on standalone `$alu` units (`|A +/- B|`).
    Computes `-(row_a + row_b) === (~row_a) + (~row_b) + 2 (mod 2^W_n)` in
    parallel with the positive sum, eliminating the serial negation CPA.
  Pass 3 (Standard Multi-Operand CSA + Radix-4 Booth-MAC):
    Compresses all remaining `$macc` (and optional `--map-mul` `$mul`) cells
    into either native SKY130HD `fa`/`ha` cells or generic `$_XOR_/$_AND_/$_OR_`
    primitives (`--generic`, recommended for ABC timing optimization across
    continuous arithmetic cones) feeding a single Kogge-Stone `$alu`.
"""
import argparse
import json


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


def decode_macc_cell(cell: dict) -> tuple:
    """Exact port-for-port Python mirror of Yosys kernel/macc.h Macc::from_cell."""
    port_a = cell["connections"].get("A", [])
    bit_ports = list(cell["connections"].get("B", []))
    cfg_str = cell["parameters"]["CONFIG"]
    cfg_w = param_int(cell, "CONFIG_WIDTH", len(cfg_str))
    cfg_bits = [cfg_str[len(cfg_str) - 1 - i] == "1" for i in range(cfg_w)]

    cur = 0
    num_bits = 0
    for i in range(4):
        if cfg_bits[cur]:
            num_bits |= 1 << i
        cur += 1

    ports = []
    a_cur = 0
    while a_cur < len(port_a):
        is_signed = cfg_bits[cur]
        cur += 1
        do_sub = cfg_bits[cur]
        cur += 1
        sz_a = 0
        for i in range(num_bits):
            if cfg_bits[cur]:
                sz_a |= 1 << i
            cur += 1
        in_a = port_a[a_cur : a_cur + sz_a]
        a_cur += sz_a
        sz_b = 0
        for i in range(num_bits):
            if cfg_bits[cur]:
                sz_b |= 1 << i
            cur += 1
        in_b = port_a[a_cur : a_cur + sz_b]
        a_cur += sz_b
        if sz_a or sz_b:
            ports.append((in_a, in_b, is_signed, do_sub))

    assert cur == cfg_w, f"CONFIG cursor mismatch: {cur} != {cfg_w}"
    assert a_cur == len(port_a), f"A cursor mismatch: {a_cur} != {len(port_a)}"
    return ports, bit_ports


def build_consumer_index(mod: dict) -> tuple:
    """Return (bit_consumers, port_out_bits) across all cells & module output ports."""
    bit_consumers = {}
    for cn, c in mod.get("cells", {}).items():
        dirs = c.get("port_directions", {})
        for p, bits in c.get("connections", {}).items():
            if dirs.get(p) == "output":
                continue
            for b in bits:
                if isinstance(b, int):
                    bit_consumers.setdefault(b, set()).add((cn, p))
    port_out_bits = set()
    for pinfo in mod.get("ports", {}).values():
        if pinfo.get("direction") in ("output", "inout"):
            for b in pinfo.get("bits", []):
                if isinstance(b, int):
                    port_out_bits.add(b)
    return bit_consumers, port_out_bits


def bits_unused(bits: list, bit_consumers: dict, port_out_bits: set) -> bool:
    for b in bits:
        if isinstance(b, int):
            if b in port_out_bits or bit_consumers.get(b):
                return False
    return True


def has_xz(bits: list) -> bool:
    return any(b in ("x", "z") for b in bits)


class CSABuilder:
    def __init__(self, mod: dict, alloc_bit: int, uid_start: int, use_sky130_fa: bool = False, drive: str = "1"):
        self.mod = mod
        self.cells = mod["cells"]
        self.netnames = mod.setdefault("netnames", {})
        self.alloc_bit = alloc_bit
        self.uid = uid_start
        self.use_sky130_fa = use_sky130_fa
        self.drive = drive
        self.not_cache = {}
        self.stats = {
            "fa": 0,
            "ha": 0,
            "booth_muls": 0,
            "macc_mapped": 0,
            "fma_shift_fused": 0,
            "compound_neg_fused": 0,
            "compound_neg_standalone": 0,
        }

    def new_bit(self) -> int:
        b = self.alloc_bit
        self.alloc_bit += 1
        self.netnames[f"$of_csa_w_{b}"] = {"hide_name": 1, "bits": [b], "attributes": {}}
        return b

    def new_id(self, prefix: str) -> str:
        self.uid += 1
        return f"$of_csa_{prefix}_{self.uid}"

    def mk_not(self, a):
        if a == "0":
            return "1"
        if a == "1":
            return "0"
        if a in self.not_cache:
            return self.not_cache[a]
        y = self.new_bit()
        self.cells[self.new_id("not")] = {
            "hide_name": 1,
            "type": "$_NOT_",
            "parameters": {},
            "attributes": {},
            "port_directions": {"A": "input", "Y": "output"},
            "connections": {"A": [a], "Y": [y]},
        }
        self.not_cache[a] = y
        self.not_cache[y] = a
        return y

    def mk_and(self, a, b):
        if a == "0" or b == "0":
            return "0"
        if a == "1":
            return b
        if b == "1":
            return a
        if a == b:
            return a
        y = self.new_bit()
        self.cells[self.new_id("and")] = {
            "hide_name": 1,
            "type": "$_AND_",
            "parameters": {},
            "attributes": {},
            "port_directions": {"A": "input", "B": "input", "Y": "output"},
            "connections": {"A": [a], "B": [b], "Y": [y]},
        }
        return y

    def mk_or(self, a, b):
        if a == "1" or b == "1":
            return "1"
        if a == "0":
            return b
        if b == "0":
            return a
        if a == b:
            return a
        y = self.new_bit()
        self.cells[self.new_id("or")] = {
            "hide_name": 1,
            "type": "$_OR_",
            "parameters": {},
            "attributes": {},
            "port_directions": {"A": "input", "B": "input", "Y": "output"},
            "connections": {"A": [a], "B": [b], "Y": [y]},
        }
        return y

    def mk_xor(self, a, b):
        if a == "0":
            return b
        if b == "0":
            return a
        if a == "1":
            return self.mk_not(b)
        if b == "1":
            return self.mk_not(a)
        if a == b:
            return "0"
        y = self.new_bit()
        self.cells[self.new_id("xor")] = {
            "hide_name": 1,
            "type": "$_XOR_",
            "parameters": {},
            "attributes": {},
            "port_directions": {"A": "input", "B": "input", "Y": "output"},
            "connections": {"A": [a], "B": [b], "Y": [y]},
        }
        return y

    def mk_ha(self, a, b):
        """Half adder: a + b = sum + 2*cout."""
        if a == "0":
            return b, "0"
        if b == "0":
            return a, "0"
        if a == "1":
            return self.mk_not(b), b
        if b == "1":
            return self.mk_not(a), a
        if a == b:
            return "0", a
        self.stats["ha"] += 1
        if self.use_sky130_fa:
            s, co = self.new_bit(), self.new_bit()
            self.cells[self.new_id("ha")] = {
                "hide_name": 1,
                "type": f"sky130_fd_sc_hd__ha_{self.drive}",
                "parameters": {},
                "attributes": {},
                "port_directions": {"A": "input", "B": "input", "SUM": "output", "COUT": "output"},
                "connections": {"A": [a], "B": [b], "SUM": [s], "COUT": [co]},
            }
            return s, co
        return self.mk_xor(a, b), self.mk_and(a, b)

    def mk_fa(self, a, b, ci):
        """Full adder: a + b + ci = sum + 2*cout."""
        if ci == "0":
            return self.mk_ha(a, b)
        if b == "0":
            return self.mk_ha(a, ci)
        if a == "0":
            return self.mk_ha(b, ci)
        self.stats["fa"] += 1
        if self.use_sky130_fa:
            s, co = self.new_bit(), self.new_bit()
            self.cells[self.new_id("fa")] = {
                "hide_name": 1,
                "type": f"sky130_fd_sc_hd__fa_{self.drive}",
                "parameters": {},
                "attributes": {},
                "port_directions": {
                    "A": "input", "B": "input", "CIN": "input",
                    "SUM": "output", "COUT": "output",
                },
                "connections": {"A": [a], "B": [b], "CIN": [ci], "SUM": [s], "COUT": [co]},
            }
            return s, co
        x = self.mk_xor(a, b)
        s = self.mk_xor(x, ci)
        co = self.mk_or(self.mk_and(a, b), self.mk_and(x, ci))
        return s, co

    def mk_comp42(self, a, b, c, d, cix):
        """4:2 compressor built from two 3:2 full adders (log-depth carry-free)."""
        s1, cox = self.mk_fa(a, b, c)
        s, co = self.mk_fa(s1, d, cix)
        return s, co, cox

    def add_vector(self, cols: list, const_acc: list, vec: list, is_signed: bool, do_sub: bool, width: int):
        """Add or subtract a bit-vector into bit-heap `cols` (exact mod 2^width)."""
        if not vec:
            return
        ext_b = vec[-1] if is_signed else "0"
        v = list(vec[:width])
        while len(v) < width:
            v.append(ext_b)
        if do_sub:
            v = [self.mk_not(b) for b in v]
            const_acc[0] += 1
        for i in range(width):
            if v[i] == "1":
                const_acc[0] += 1 << i
            elif v[i] != "0":
                cols[i].append(v[i])

    def add_mul_direct(
        self, cols: list, const_acc: list, a_in: list, b_in: list,
        is_signed: bool, do_sub: bool, width: int, base_shift: int = 0
    ):
        """Direct shift-and-add partial products for small multipliers (<5 bits)."""
        if len(a_in) < len(b_in):
            a_in, b_in = b_in, a_in
        eff_w = max(0, width - base_shift)
        if eff_w == 0:
            return
        ext_a = a_in[-1] if is_signed else "0"
        a = list(a_in[:eff_w])
        while len(a) < eff_w:
            a.append(ext_a)
        b = list(b_in[:eff_w])
        for i, bi in enumerate(b):
            sh = base_shift + i
            if sh >= width:
                break
            row = ["0"] * sh + [self.mk_and(a[k], bi) for k in range(width - sh)]
            is_neg_row = do_sub ^ (is_signed and i == len(b) - 1)
            self.add_vector(cols, const_acc, row, False, is_neg_row, width)

    def add_mul_booth4(
        self, cols: list, const_acc: list, a_in: list, b_in: list,
        is_signed: bool, do_sub: bool, width: int, base_shift: int = 0
    ):
        """Exact Modified Radix-4 Booth partial-product generator (signed/unsigned, +/-, arbitrary shift)."""
        if len(a_in) < len(b_in):
            a_in, b_in = b_in, a_in
        if len(b_in) < 5 or len(a_in) < 5:
            self.add_mul_direct(cols, const_acc, a_in, b_in, is_signed, do_sub, width, base_shift=base_shift)
            return

        self.stats["booth_muls"] += 1

        if is_signed:
            a_s = list(a_in)
            b_s = list(b_in)
        else:
            a_s = list(a_in) + ["0"]
            b_s = list(b_in) + ["0"]

        if len(b_s) % 2 == 1:
            b_s.append(b_s[-1])

        m_w = len(a_s) + 1
        a_1x = a_s + [a_s[-1]]
        a_2x = ["0"] + a_s

        num_groups = len(b_s) // 2
        for j in range(num_groups):
            shift = base_shift + 2 * j
            if shift >= width:
                break
            b0 = "0" if j == 0 else b_s[2 * j - 1]
            b1 = b_s[2 * j]
            b2 = b_s[2 * j + 1]
            if do_sub:
                b0 = self.mk_not(b0)
                b1 = self.mk_not(b1)
                b2 = self.mk_not(b2)

            single = self.mk_xor(b0, b1)
            dbl = self.mk_and(self.mk_not(single), self.mk_xor(b2, b1))
            neg = self.mk_and(b2, self.mk_or(single, dbl))

            if neg == "1":
                const_acc[0] += 1 << shift
            elif neg != "0":
                cols[shift].append(neg)

            for k in range(m_w):
                col_idx = shift + k
                if col_idx >= width:
                    break
                t1 = self.mk_and(single, a_1x[k])
                t2 = self.mk_and(dbl, a_2x[k])
                mag = self.mk_or(t1, t2)
                pp_bit = self.mk_xor(mag, neg)
                if k == m_w - 1:
                    inv_s = self.mk_not(pp_bit)
                    if inv_s == "1":
                        const_acc[0] += 1 << col_idx
                    elif inv_s != "0":
                        cols[col_idx].append(inv_s)
                    const_acc[0] -= 1 << col_idx
                else:
                    if pp_bit == "1":
                        const_acc[0] += 1 << col_idx
                    elif pp_bit != "0":
                        cols[col_idx].append(pp_bit)

    def compress_to_two_rows(self, cols: list, const_acc: list, width: int) -> tuple:
        """Compress bit-heap `cols` down to height <= 2 with ZERO ripple carry; return (row_a, row_b)."""
        mask = (1 << width) - 1
        cval = const_acc[0] & mask
        for i in range(width):
            if (cval >> i) & 1:
                cols[i].append("1")

        def fold_consts(c_list):
            carry_int = 0
            for i in range(width):
                ones = 0
                non_const = []
                for b in c_list[i]:
                    if b == "1":
                        ones += 1
                    elif b != "0":
                        non_const.append(b)
                tot = ones + ((carry_int >> i) & 1)
                if tot:
                    carry_int = (carry_int & ~(1 << i)) + (tot << i)
                c_list[i] = non_const
            carry_int &= mask
            for i in range(width):
                if (carry_int >> i) & 1:
                    c_list[i].append("1")

        fold_consts(cols)

        for _stage in range(64):
            max_h = max((len(c) for c in cols), default=0)
            if max_h <= 2:
                break

            nxt = [[] for _ in range(width)]
            cix_pool = [[] for _ in range(width)]

            for k in range(width):
                col = cols[k]
                idx = 0
                n = len(col)

                if max_h == 3:
                    if n == 3:
                        s, co = self.mk_fa(col[0], col[1], col[2])
                        nxt[k].append(s)
                        if k + 1 < width:
                            nxt[k + 1].append(co)
                    elif n == 2 and len(nxt[k]) >= 1:
                        s, co = self.mk_ha(col[0], col[1])
                        nxt[k].append(s)
                        if k + 1 < width:
                            nxt[k + 1].append(co)
                    else:
                        nxt[k].extend(col)
                    continue

                while n - idx >= 4:
                    a, b, c, d = col[idx], col[idx + 1], col[idx + 2], col[idx + 3]
                    idx += 4
                    cix = cix_pool[k].pop() if cix_pool[k] else "0"
                    s, co, cox = self.mk_comp42(a, b, c, d, cix)
                    nxt[k].append(s)
                    if k + 1 < width:
                        nxt[k + 1].append(co)
                        cix_pool[k + 1].append(cox)

                rem = col[idx:]
                while len(rem) >= 3:
                    a, b, c = rem.pop(), rem.pop(), rem.pop()
                    s, co = self.mk_fa(a, b, c)
                    nxt[k].append(s)
                    if k + 1 < width:
                        nxt[k + 1].append(co)

                if len(rem) == 2 and cix_pool[k]:
                    a, b, c = rem.pop(), rem.pop(), cix_pool[k].pop()
                    s, co = self.mk_fa(a, b, c)
                    nxt[k].append(s)
                    if k + 1 < width:
                        nxt[k + 1].append(co)
                elif len(rem) == 2 and max_h > 3 and k + 1 < width and len(cols[k + 1]) >= 2:
                    a, b = rem.pop(), rem.pop()
                    s, co = self.mk_ha(a, b)
                    nxt[k].append(s)
                    nxt[k + 1].append(co)

                nxt[k].extend(rem)
                nxt[k].extend(cix_pool[k])

            cols = nxt
            fold_consts(cols)

        row_a = [cols[i][0] if len(cols[i]) >= 1 else "0" for i in range(width)]
        row_b = [cols[i][1] if len(cols[i]) >= 2 else "0" for i in range(width)]
        return row_a, row_b

    def emit_alu(self, row_a: list, row_b: list, y_bits: list, ci: str = "0", bi: str = "0", tag: str = "cpa"):
        width = len(y_bits)
        x_wire = [self.new_bit() for _ in range(width)]
        co_wire = [self.new_bit() for _ in range(width)]
        self.cells[self.new_id(tag)] = {
            "hide_name": 1,
            "type": "$alu",
            "parameters": {
                "A_SIGNED": int_to_bin32(0),
                "A_WIDTH": int_to_bin32(width),
                "B_SIGNED": int_to_bin32(0),
                "B_WIDTH": int_to_bin32(width),
                "Y_WIDTH": int_to_bin32(width),
            },
            "attributes": {},
            "port_directions": {
                "A": "input", "B": "input", "CI": "input", "BI": "input",
                "Y": "output", "X": "output", "CO": "output",
            },
            "connections": {
                "A": list(row_a),
                "B": list(row_b),
                "CI": [ci],
                "BI": [bi],
                "Y": list(y_bits),
                "X": x_wire,
                "CO": co_wire,
            },
        }

    def compress_and_emit_alu(self, cols: list, const_acc: list, y_bits: list, tag: str = "cpa") -> tuple:
        row_a, row_b = self.compress_to_two_rows(cols, const_acc, len(y_bits))
        self.emit_alu(row_a, row_b, y_bits, tag=tag)
        return row_a, row_b

    def emit_parallel_neg_from_two_rows(self, row_a: list, row_b: list, y_neg_bits: list):
        """Exact parallel late-complement adder: y_neg = -(row_a + row_b) mod 2^{W_n}."""
        w_n = len(y_neg_bits)
        neg_cols = [[] for _ in range(w_n)]
        neg_const = [0]
        self.add_vector(neg_cols, neg_const, row_a[:w_n], False, True, w_n)
        self.add_vector(neg_cols, neg_const, row_b[:w_n], False, True, w_n)
        self.compress_and_emit_alu(neg_cols, neg_const, y_neg_bits, tag="cpa_neg")


def find_shifted_macc_alu_match(
    m_cn: str, m_c: dict, cells: dict, bit_consumers: dict, port_out_bits: set, map_mul: bool
):
    """Detect `(A*B)<<shift + other + ci` where m_cn feeds ONLY one downstream `$alu` without wrap."""
    if m_c["type"] == "$macc":
        all_in = list(m_c["connections"].get("A", [])) + list(m_c["connections"].get("B", []))
        if has_xz(all_in):
            return None
        ports, bit_ports = decode_macc_cell(m_c)
    elif map_mul and m_c["type"] == "$mul":
        a_in = m_c["connections"].get("A", [])
        b_in = m_c["connections"].get("B", [])
        if min(len(a_in), len(b_in)) < 5 or has_xz(a_in) or has_xz(b_in):
            return None
        is_signed = bool(param_int(m_c, "A_SIGNED", 0))
        ports = [(a_in, b_in, is_signed, False)]
        bit_ports = []
    else:
        return None

    y_m = m_c["connections"].get("Y", [])
    w_m = len(y_m)
    if w_m < 8:
        return None

    consumers = set()
    for b in y_m:
        if isinstance(b, int):
            if b in port_out_bits:
                return None
            consumers |= bit_consumers.get(b, set())
    if len(consumers) != 1:
        return None
    alu_cn, port_p = next(iter(consumers))
    if port_p not in ("A", "B") or alu_cn not in cells:
        return None
    alu_c = cells[alu_cn]
    if alu_c["type"] != "$alu":
        return None

    if not bits_unused(alu_c["connections"].get("X", []), bit_consumers, port_out_bits):
        return None
    if not bits_unused(alu_c["connections"].get("CO", []), bit_consumers, port_out_bits):
        return None
    bi = alu_c["connections"].get("BI", ["0"])
    if bi != ["0"]:
        return None
    if has_xz(alu_c["connections"].get("A", [])) or has_xz(alu_c["connections"].get("B", [])) or has_xz(alu_c["connections"].get("CI", [])):
        return None

    p_bits = alu_c["connections"].get(port_p, [])
    p_signed = bool(param_int(alu_c, f"{port_p}_SIGNED", 0))
    w_u = len(alu_c["connections"].get("Y", []))
    if len(p_bits) < w_m:
        return None

    shift = 0
    while shift < len(p_bits) and p_bits[shift] == "0":
        shift += 1
    if shift + w_m > len(p_bits):
        return None
    if p_bits[shift : shift + w_m] != y_m:
        return None
    pad = p_bits[shift + w_m :]
    if p_signed:
        if any(b != y_m[-1] for b in pad):
            return None
    else:
        if any(b != "0" for b in pad):
            return None

    if w_u > shift + w_m:
        if len(ports) != 1 or len(bit_ports) != 0:
            return None
        in_a, in_b, is_signed, do_sub = ports[0]
        if len(in_b) == 0 or do_sub:
            return None
        if len(in_a) + len(in_b) > w_m:
            return None
        if is_signed != p_signed:
            return None

    return (alu_cn, port_p, shift, ports, bit_ports)


def find_downstream_neg_alu(
    u_cn: str, u_c: dict, cells: dict, bit_consumers: dict, port_out_bits: set, min_width: int
):
    """Find a downstream negate `$alu` (`0 - Y_u[0..W_n-1]`, BI=1, CI=1, A=0) driven by `u_cn`."""
    y_u = u_c["connections"].get("Y", [])
    w_u = len(y_u)
    if w_u < min_width:
        return None
    cand_cns = set()
    for b in y_u[:min_width]:
        if isinstance(b, int):
            for c_nm, c_p in bit_consumers.get(b, set()):
                if c_nm != u_cn and c_p == "B":
                    cand_cns.add(c_nm)
    for neg_cn in sorted(cand_cns):
        neg_c = cells.get(neg_cn)
        if not neg_c or neg_c["type"] != "$alu":
            continue
        if neg_c["connections"].get("BI") != ["1"] or neg_c["connections"].get("CI") != ["1"]:
            continue
        a_neg = neg_c["connections"].get("A", [])
        if any(b != "0" for b in a_neg):
            continue
        b_neg = neg_c["connections"].get("B", [])
        y_neg = neg_c["connections"].get("Y", [])
        w_n = len(y_neg)
        if w_n < min_width or w_n > w_u or len(b_neg) != w_n:
            continue
        if b_neg != y_u[:w_n]:
            continue
        if not bits_unused(neg_c["connections"].get("X", []), bit_consumers, port_out_bits):
            continue
        if not bits_unused(neg_c["connections"].get("CO", []), bit_consumers, port_out_bits):
            continue
        return neg_cn
    return None


def process_module(
    mod: dict, mname: str, use_sky130_fa: bool, drive: str, map_mul: bool,
    enable_fma_shift: bool = True, enable_compound_neg: bool = True, min_compound_width: int = 16
) -> dict:
    cells = mod.get("cells", {})
    if not cells:
        return {}

    builder = CSABuilder(mod, next_free_bit(mod), 0, use_sky130_fa=use_sky130_fa, drive=drive)
    bit_consumers, port_out_bits = build_consumer_index(mod)
    consumed_cells = set()

    # Pass 1 + 2A: Late-Addend-Aware Shift-Transparent MACC/MUL -> ALU Fusion (+ Compound Negate)
    if enable_fma_shift:
        alu_claims = {}
        for cn, c in list(cells.items()):
            if cn in consumed_cells or c["type"] not in ("$macc", "$mul"):
                continue
            match = find_shifted_macc_alu_match(cn, c, cells, bit_consumers, port_out_bits, map_mul)
            if match is None:
                continue
            alu_cn, port_p, shift, ports, bit_ports = match
            if alu_cn in alu_claims:
                continue
            alu_claims[alu_cn] = (cn, port_p, shift, ports, bit_ports)

        for alu_cn, (m_cn, port_p, shift, ports, bit_ports) in alu_claims.items():
            if m_cn in consumed_cells or alu_cn in consumed_cells:
                continue
            alu_c = cells[alu_cn]
            neg_cn = None
            if enable_compound_neg:
                neg_cn = find_downstream_neg_alu(
                    alu_cn, alu_c, cells, bit_consumers, port_out_bits, min_width=min_compound_width
                )
                if neg_cn in consumed_cells:
                    neg_cn = None

            cells.pop(m_cn)
            alu_c = cells.pop(alu_cn)
            consumed_cells.add(m_cn)
            consumed_cells.add(alu_cn)

            y_u = alu_c["connections"]["Y"]
            w_u = len(y_u)

            # Compress early multiplier partial products first -> merge late addend in 1 stage
            mul_cols = [[] for _ in range(w_u)]
            mul_const = [0]
            for in_a, in_b, is_signed, do_sub in ports:
                if len(in_b) == 0:
                    sh_vec = ["0"] * shift + list(in_a)
                    builder.add_vector(mul_cols, mul_const, sh_vec, is_signed, do_sub, w_u)
                else:
                    builder.add_mul_booth4(mul_cols, mul_const, in_a, in_b, is_signed, do_sub, w_u, base_shift=shift)
            for b in bit_ports:
                if shift < w_u:
                    if b == "1":
                        mul_const[0] += 1 << shift
                    elif b != "0":
                        mul_cols[shift].append(b)
            prod_a, prod_b = builder.compress_to_two_rows(mul_cols, mul_const, w_u)

            cols = [[] for _ in range(w_u)]
            const_acc = [0]
            builder.add_vector(cols, const_acc, prod_a, False, False, w_u)
            builder.add_vector(cols, const_acc, prod_b, False, False, w_u)

            other_p = "B" if port_p == "A" else "A"
            other_bits = alu_c["connections"].get(other_p, [])
            other_signed = bool(param_int(alu_c, f"{other_p}_SIGNED", 0))
            builder.add_vector(cols, const_acc, other_bits, other_signed, False, w_u)

            ci_bits = alu_c["connections"].get("CI", ["0"])
            if ci_bits:
                ci_b = ci_bits[0]
                if ci_b == "1":
                    const_acc[0] += 1
                elif ci_b != "0":
                    cols[0].append(ci_b)

            row_a, row_b = builder.compress_and_emit_alu(cols, const_acc, y_u, tag="fma_pos")
            builder.stats["macc_mapped"] += 1
            builder.stats["fma_shift_fused"] += 1

            if neg_cn is not None and neg_cn in cells:
                neg_c = cells.pop(neg_cn)
                consumed_cells.add(neg_cn)
                builder.emit_parallel_neg_from_two_rows(row_a, row_b, neg_c["connections"]["Y"])
                builder.stats["compound_neg_fused"] += 1
                print(
                    f"OF_CSA_FMA_COMPOUND {mname}: fused {m_cn} (<<{shift}) + {alu_cn} (W={w_u})"
                    f" + parallel_neg {neg_cn} (W={len(neg_c['connections']['Y'])})"
                )
            else:
                print(f"OF_CSA_FMA_SHIFT {mname}: fused {m_cn} (<<{shift}) + {alu_cn} (W={w_u})")

    # Pass 2B: Standalone `$alu -> negate $alu` Compound Late-Complement Fusion
    if enable_compound_neg:
        for u_cn, u_c in list(cells.items()):
            if u_cn in consumed_cells or u_c["type"] != "$alu":
                continue
            bi_u = u_c["connections"].get("BI", ["0"])
            if bi_u not in (["0"], ["1"]):
                continue
            if has_xz(u_c["connections"].get("A", [])) or has_xz(u_c["connections"].get("B", [])) or has_xz(u_c["connections"].get("CI", [])):
                continue
            neg_cn = find_downstream_neg_alu(
                u_cn, u_c, cells, bit_consumers, port_out_bits, min_width=min_compound_width
            )
            if neg_cn is None or neg_cn in consumed_cells or neg_cn not in cells:
                continue

            neg_c = cells.pop(neg_cn)
            consumed_cells.add(neg_cn)
            y_neg = neg_c["connections"]["Y"]
            w_n = len(y_neg)

            a_u = u_c["connections"].get("A", [])
            b_u = u_c["connections"].get("B", [])
            a_s = bool(param_int(u_c, "A_SIGNED", 0))
            b_s = bool(param_int(u_c, "B_SIGNED", 0))
            ci_u = u_c["connections"].get("CI", ["0"])[0]

            neg_cols = [[] for _ in range(w_n)]
            neg_const = [0]
            if bi_u == ["0"]:
                builder.add_vector(neg_cols, neg_const, a_u, a_s, True, w_n)
                builder.add_vector(neg_cols, neg_const, b_u, b_s, True, w_n)
                if ci_u == "1":
                    neg_const[0] -= 1
                elif ci_u != "0":
                    neg_cols[0].append(builder.mk_not(ci_u))
                    neg_const[0] -= 1
            else:
                builder.add_vector(neg_cols, neg_const, b_u, b_s, False, w_n)
                builder.add_vector(neg_cols, neg_const, a_u, a_s, True, w_n)
                if ci_u == "0":
                    neg_const[0] += 1
                elif ci_u != "1":
                    neg_cols[0].append(builder.mk_not(ci_u))

            builder.compress_and_emit_alu(neg_cols, neg_const, y_neg, tag="alu_pneg")
            builder.stats["compound_neg_standalone"] += 1
            print(f"OF_CSA_COMPOUND_ALU {mname}: parallel_neg {neg_cn} (W={w_n}) alongside {u_cn} (BI={bi_u[0]})")

    # Pass 3: Standard Multi-Operand CSA + Radix-4 Booth-MAC on Remaining Cells
    targets = []
    for cn, c in list(cells.items()):
        if cn in consumed_cells:
            continue
        if c["type"] == "$macc":
            targets.append(cn)
        elif map_mul and c["type"] == "$mul":
            wa = len(c["connections"].get("A", []))
            wb = len(c["connections"].get("B", []))
            if min(wa, wb) >= 5:
                targets.append(cn)

    for cn in targets:
        c = cells.pop(cn)
        y_bits = c["connections"]["Y"]
        width = len(y_bits)
        cols = [[] for _ in range(width)]
        const_acc = [0]

        if c["type"] == "$macc":
            ports, bit_ports = decode_macc_cell(c)
            all_in = list(c["connections"].get("A", [])) + list(c["connections"].get("B", []))
            if has_xz(all_in):
                cells[cn] = c
                continue
            for in_a, in_b, is_signed, do_sub in ports:
                if len(in_b) == 0:
                    builder.add_vector(cols, const_acc, in_a, is_signed, do_sub, width)
                else:
                    builder.add_mul_booth4(cols, const_acc, in_a, in_b, is_signed, do_sub, width)
            for b in bit_ports:
                if b == "1":
                    const_acc[0] += 1
                elif b != "0":
                    cols[0].append(b)
            builder.stats["macc_mapped"] += 1
        else:
            a_in = c["connections"]["A"]
            b_in = c["connections"]["B"]
            is_signed = bool(param_int(c, "A_SIGNED", 0))
            builder.add_mul_booth4(cols, const_acc, a_in, b_in, is_signed, False, width)
            builder.stats["macc_mapped"] += 1

        builder.compress_and_emit_alu(cols, const_acc, y_bits)

    return builder.stats


def main() -> None:
    ap = argparse.ArgumentParser(description="OpenFusion Shift-Transparent FMA + Compound Prefix + CSA Pass")
    ap.add_argument("--in-json", required=True)
    ap.add_argument("--out-json", required=True)
    ap.add_argument("--generic", action="store_true", help="Emit generic $_XOR_/$_AND_/$_OR_ gates (PDK-agnostic, recommended)")
    ap.add_argument("--drive", default="1", choices=["1", "2", "4"], help="SKY130HD fa/ha drive suffix when not --generic")
    ap.add_argument("--map-mul", action="store_true", help="Also map standalone >=5x5 $mul cells")
    ap.add_argument("--min-compound-width", type=int, default=16, help="Min bitwidth for compound late-complement")
    ap.add_argument("--no-fma-shift", action="store_true")
    ap.add_argument("--no-compound-neg", action="store_true")
    args = ap.parse_args()

    with open(args.in_json) as f:
        data = json.load(f)

    tot = {
        "fa": 0, "ha": 0, "booth_muls": 0, "macc_mapped": 0,
        "fma_shift_fused": 0, "compound_neg_fused": 0, "compound_neg_standalone": 0,
    }
    for mname, mod in data.get("modules", {}).items():
        if mod.get("attributes", {}).get("blackbox") == "0000000000000001":
            continue
        st = process_module(
            mod, mname, use_sky130_fa=not args.generic, drive=args.drive, map_mul=args.map_mul,
            enable_fma_shift=not args.no_fma_shift,
            enable_compound_neg=not args.no_compound_neg,
            min_compound_width=args.min_compound_width,
        )
        if st and (st.get("macc_mapped", 0) > 0 or st.get("compound_neg_standalone", 0) > 0):
            print(f"OF_CSA_MACC {mname}: {st}")
            for k in tot:
                tot[k] += st[k]

    print(f"OF_CSA_MACC_SUMMARY {tot}")
    with open(args.out_json, "w") as f:
        json.dump(data, f)


if __name__ == "__main__":
    main()
