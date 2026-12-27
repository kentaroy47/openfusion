#!/usr/bin/env python3
"""
of_si_miller.py — OpenFusion-STA Timing-Window-Aware Miller SI Pre-Processor

Stock OpenSTA reads coupled SPEF (*CAP id nodeA nodeB cap) by grounding coupling
capacitors at 1.0x (zero crosstalk delta-delay), causing a 250-450 ps blindspot
versus commercial SI-aware static timing signoff on coupled layouts.

This pure-OSS engine reads:
  1) Coupled SPEF from OpenRCX (or any standard IEEE 1481 SPEF)
  2) Pass-1 OpenSTA per-net timing windows & slews (early/late arrival, max slew)

And emits distributed node-level SI-effective SPEFs:
  - setup_spef: coupling cap C_cc scaled by MCF_setup = 1.0 + k_si (late / max)
  - hold_spef : coupling cap C_cc scaled by MCF_hold  = 1.0 - k_si (early / min)
  - report    : Top-100 SI victim nets ranked by effective Miller delta-cap
                (directly feeding OpenFusion Layer-3 Post-Route ECO!)
"""
import argparse
import json
import math
import re
from collections import defaultdict
from pathlib import Path
from typing import Optional


def load_windows(win_path: Path):
    """Load TSV: net_name  early_ns  late_ns  slew_ns  is_clk  slack_ns"""
    wins = {}
    if not win_path or not win_path.exists():
        return wins
    with win_path.open("r", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) < 5:
                continue
            name = parts[0]
            try:
                early = float(parts[1])
                late = float(parts[2])
                slew = float(parts[3])
                is_clk = int(parts[4])
                slack = float(parts[5]) if len(parts) > 5 else 999.0
            except ValueError:
                continue
            wins[name] = (early, late, slew, is_clk, slack)
    return wins


def norm_net_name(raw: str) -> str:
    """Normalize SPEF escaped net names to match OpenSTA get_full_name."""
    return raw.replace(r"\[", "[").replace(r"\]", "]").replace(r"\/", "/")


def compute_k_si(v_win, a_win, alpha: float, clk_boost: float = 1.10) -> float:
    """Physics-based timing-window + slew-ratio Miller coupling factor k_si in [0, 1]."""
    if v_win is None or a_win is None:
        # Unknown/unconstrained aggressor: conservative partial coupling
        return 0.50 * alpha

    v_e, v_l, v_s, v_clk, _ = v_win
    a_e, a_l, a_s, a_clk, _ = a_win

    # Guard invalid/constant nets (never switch -> zero crosstalk!)
    if a_e > 1e5 or a_l < -1e5:
        return 0.0
    if v_e > 1e5 or v_l < -1e5:
        return 0.0

    # Timing window overlap check with physical transition guard (+/- 1.5 * slew)
    guard_a = max(0.03, 1.5 * a_s)
    guard_v = max(0.03, 1.5 * v_s)
    if (a_l + guard_a) < (v_e - guard_v) or (v_l + guard_v) < (a_e - guard_a):
        return 0.0

    # Slew ratio: fast aggressor on slow victim induces stronger Miller delta-delay
    s_ratio = v_s / max(a_s, 0.015)
    # Smoothly map s_ratio around 1.0 -> [0.45, 1.25]
    slew_factor = min(1.25, max(0.45, math.pow(s_ratio, 0.45)))

    k = alpha * slew_factor
    if a_clk and not v_clk:
        k *= clk_boost
    return min(1.0, max(0.0, k))


def process_spef(
    in_spef: Path,
    win_tsv: Path,
    out_setup: Optional[Path],
    out_hold: Optional[Path],
    out_report: Optional[Path],
    alpha_setup: float = 0.85,
    alpha_hold: float = 0.70,
):
    wins = load_windows(win_tsv)
    name_map = {}  # "*123" -> raw_name
    norm_map = {}  # "*123" -> normalized_name

    # First quick scan for *NAME_MAP (always at top of SPEF)
    in_namemap = False
    with in_spef.open("r", errors="replace") as f:
        for line in f:
            s = line.strip()
            if s.startswith("*NAME_MAP"):
                in_namemap = True
                continue
            if in_namemap:
                if s.startswith("*PORTS") or s.startswith("*D_NET") or s.startswith("*DEFINE"):
                    break
                if s.startswith("*"):
                    parts = s.split(None, 1)
                    if len(parts) == 2:
                        name_map[parts[0]] = parts[1]
                        norm_map[parts[0]] = norm_net_name(parts[1])

    def lookup_win(tok: str):
        # tok may be "*123:4" or "net_name:4"
        base = tok.split(":", 1)[0]
        if base in norm_map:
            nm = norm_map[base]
            w = wins.get(nm)
            if w is not None:
                return w, nm
            raw = name_map[base]
            return wins.get(raw), nm
        nm = norm_net_name(base)
        return wins.get(nm), nm

    fs = out_setup.open("w") if out_setup else None
    fh = out_hold.open("w") if out_hold else None

    cur_net_tok = None
    cur_net_name = ""
    cur_net_win = None
    cur_conn_tokens = set()
    in_cap = False
    in_conn = False
    cur_cap_lines_setup = []
    cur_cap_lines_hold = []
    cur_dnet_header_prefix = ""
    cur_total_gnd = 0.0
    cur_total_cc = 0.0
    cur_delta_setup = 0.0
    cur_delta_hold = 0.0
    cur_aggr_contrib = defaultdict(float)

    # Global stats
    n_nets = 0
    n_cc_total = 0
    n_cc_overlap = 0
    sum_gnd = 0.0
    sum_cc = 0.0
    sum_delta_setup = 0.0
    sum_delta_hold = 0.0
    victim_stats = []  # (delta_setup, cc_total, tot_cap, slack, net_name, top_aggr)

    def flush_net():
        nonlocal n_nets, sum_gnd, sum_cc, sum_delta_setup, sum_delta_hold
        if cur_net_tok is None:
            return
        n_nets += 1
        sum_gnd += cur_total_gnd
        sum_cc += cur_total_cc
        sum_delta_setup += cur_delta_setup
        sum_delta_hold += cur_delta_hold

        tot_base = cur_total_gnd + cur_total_cc
        tot_s = max(1e-9, tot_base + cur_delta_setup)
        tot_h = max(1e-9, tot_base - cur_delta_hold)

        if cur_delta_setup > 0.0:
            slk = cur_net_win[4] if cur_net_win is not None else 999.0
            top_a = ""
            if cur_aggr_contrib:
                ta_name, ta_val = max(cur_aggr_contrib.items(), key=lambda kv: kv[1])
                top_a = f"{ta_name} ({ta_val:.5f})"
            victim_stats.append((cur_delta_setup, cur_total_cc, tot_base, slk, cur_net_name, top_a))

        if fs:
            fs.write(f"*D_NET {cur_net_tok} {tot_s:.6g}\n")
            for ln in cur_cap_lines_setup:
                fs.write(ln)
        if fh:
            fh.write(f"*D_NET {cur_net_tok} {tot_h:.6g}\n")
            for ln in cur_cap_lines_hold:
                fh.write(ln)

    with in_spef.open("r", errors="replace") as f:
        for line in f:
            s = line.strip()
            if s.startswith("*D_NET "):
                parts = s.split()
                cur_net_tok = parts[1]
                cur_net_win, cur_net_name = lookup_win(cur_net_tok)
                cur_conn_tokens = set()
                in_cap = False
                in_conn = False
                cur_cap_lines_setup = []
                cur_cap_lines_hold = []
                cur_total_gnd = 0.0
                cur_total_cc = 0.0
                cur_delta_setup = 0.0
                cur_delta_hold = 0.0
                cur_aggr_contrib.clear()
                continue

            if cur_net_tok is None:
                if fs:
                    fs.write(line)
                if fh:
                    fh.write(line)
                continue

            if s == "*END":
                cur_cap_lines_setup.append(line)
                cur_cap_lines_hold.append(line)
                flush_net()
                cur_net_tok = None
                in_cap = False
                in_conn = False
                continue

            if s == "*CONN":
                in_conn = True
                in_cap = False
                cur_cap_lines_setup.append(line)
                cur_cap_lines_hold.append(line)
                continue

            if in_conn and (s.startswith("*P ") or s.startswith("*I ") or s.startswith("*N ")):
                ctoks = s.split()
                if len(ctoks) >= 2:
                    cur_conn_tokens.add(ctoks[1])
                cur_cap_lines_setup.append(line)
                cur_cap_lines_hold.append(line)
                continue

            if s == "*CAP":
                in_cap = True
                in_conn = False
                cur_cap_lines_setup.append(line)
                cur_cap_lines_hold.append(line)
                continue

            if s.startswith("*RES"):
                in_cap = False
                in_conn = False
                cur_cap_lines_setup.append(line)
                cur_cap_lines_hold.append(line)
                continue

            if in_cap and s and s[0].isdigit():
                toks = s.split()
                if len(toks) == 3:
                    # Ground cap: id node val
                    cid, n1, val_s = toks
                    val = float(val_s)
                    cur_total_gnd += val
                    cur_cap_lines_setup.append(line)
                    cur_cap_lines_hold.append(line)
                elif len(toks) == 4:
                    # Coupling cap: id nodeA nodeB val
                    # Some extractors put victim first; OpenRCX uses canonical order so victim may be n1 OR n2!
                    cid, n1, n2, val_s = toks
                    val = float(val_s)
                    n1_base = n1.split(":", 1)[0]
                    n2_base = n2.split(":", 1)[0]
                    n1_is_vic = (
                        n1_base == cur_net_tok
                        or n1 in cur_conn_tokens
                        or norm_net_name(n1_base) == cur_net_name
                    )
                    n2_is_vic = (
                        n2_base == cur_net_tok
                        or n2 in cur_conn_tokens
                        or norm_net_name(n2_base) == cur_net_name
                    )
                    if n1_is_vic or not n2_is_vic:
                        v_node, a_node = n1, n2
                    else:
                        v_node, a_node = n2, n1
                    cur_total_cc += val
                    n_cc_total += 1
                    a_win, a_name = lookup_win(a_node)
                    ks = compute_k_si(cur_net_win, a_win, alpha_setup)
                    kh = compute_k_si(cur_net_win, a_win, alpha_hold)
                    if ks > 0.0:
                        n_cc_overlap += 1
                        cur_aggr_contrib[a_name] += val * ks
                    c_eff_s = val * (1.0 + ks)
                    c_eff_h = max(1e-9, val * (1.0 - kh))
                    cur_delta_setup += val * ks
                    cur_delta_hold += val * kh
                    # Emit effective grounded cap at exact victim node v_node so OpenSTA
                    # computes exact distributed RC delay & slew with Miller SI!
                    cur_cap_lines_setup.append(f"{cid} {v_node} {c_eff_s:.6g}\n")
                    cur_cap_lines_hold.append(f"{cid} {v_node} {c_eff_h:.6g}\n")
                else:
                    cur_cap_lines_setup.append(line)
                    cur_cap_lines_hold.append(line)
            else:
                cur_cap_lines_setup.append(line)
                cur_cap_lines_hold.append(line)

    if fs:
        fs.close()
    if fh:
        fh.close()

    cc_ratio = 100.0 * sum_cc / max(sum_gnd + sum_cc, 1e-12)
    ov_ratio = 100.0 * n_cc_overlap / max(n_cc_total, 1)
    eff_boost = 100.0 * sum_delta_setup / max(sum_gnd + sum_cc, 1e-12)
    summary = {
        "nets": n_nets,
        "cc_caps": n_cc_total,
        "cc_overlap_pct": round(ov_ratio, 2),
        "cc_share_of_total_cap_pct": round(cc_ratio, 2),
        "setup_effective_cap_boost_pct": round(eff_boost, 2),
        "alpha_setup": alpha_setup,
        "alpha_hold": alpha_hold,
    }
    print(f"OF_SI_MILLER_SUMMARY: {json.dumps(summary)}")

    if out_report:
        # Rank critical-cone victims first (slack < 0.3 ns), then by delta_setup
        victim_stats.sort(key=lambda r: (0 if r[3] < 0.3 else 1, -r[0]))
        with out_report.open("w") as rf:
            rf.write(f"# OpenFusion-STA Miller SI Victim Report\n")
            rf.write(f"# Summary: {json.dumps(summary)}\n")
            rf.write(f"{'Rank':>4s}  {'Slack(ns)':>9s}  {'dC_SI':>10s}  {'C_cc':>10s}  {'C_tot':>10s}  {'SI_pct':>6s}  {'Victim Net':45s}  Top Aggressor\n")
            for idx, (ds, cc, tot, slk, vname, topa) in enumerate(victim_stats[:100], 1):
                pct = 100.0 * ds / max(tot, 1e-12)
                rf.write(f"{idx:4d}  {slk:+9.3f}  {ds:10.5f}  {cc:10.5f}  {tot:10.5f}  {pct:5.1f}%  {vname:45s}  {topa}\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in-spef", required=True, type=Path)
    ap.add_argument("--win-tsv", required=True, type=Path)
    ap.add_argument("--out-setup", type=Path, default=None)
    ap.add_argument("--out-hold", type=Path, default=None)
    ap.add_argument("--out-report", type=Path, default=None)
    ap.add_argument("--alpha-setup", type=float, default=0.85)
    ap.add_argument("--alpha-hold", type=float, default=0.70)
    args = ap.parse_args()
    process_spef(
        args.in_spef, args.win_tsv, args.out_setup, args.out_hold, args.out_report,
        args.alpha_setup, args.alpha_hold,
    )


if __name__ == "__main__":
    main()
