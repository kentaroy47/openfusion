#!/usr/bin/env python3
"""
of_audit_spef_corr.py — Per-Net SPEF Correlation Auditor:
  Compares Pure-OSS OpenRCX Coupled SPEF vs Reference Coupled SPEF
  across R_total, C_gnd, C_cc, and C_total (handling different *NAME_MAP & units).
"""
import argparse
import json
import math
from pathlib import Path


def parse_spef_summary(path: Path):
    """Return dict: norm_net_name -> (r_ohm, c_gnd_ff, c_cc_ff, c_tot_ff)."""
    c_scale_to_ff = 1000.0  # default 1 PF = 1000 fF
    r_scale_to_ohm = 1000.0 # default 1 KOHM = 1000 ohm
    name_map = {}
    in_nm = False
    nets = {}

    cur_net = None
    in_cap = False
    in_res = False
    r_sum = 0.0
    cg_sum = 0.0
    cc_sum = 0.0

    def norm(s: str) -> str:
        return s.replace(r"\[", "[").replace(r"\]", "]").replace(r"\/", "/")

    with path.open("r", errors="replace") as f:
        for line in f:
            s = line.strip()
            if not s:
                continue
            if s.startswith("*C_UNIT"):
                u = s.split()[-1].upper()
                if u == "PF":
                    c_scale_to_ff = 1000.0
                elif u == "FF":
                    c_scale_to_ff = 1.0
                elif u == "NF":
                    c_scale_to_ff = 1e6
                continue
            if s.startswith("*R_UNIT"):
                u = s.split()[-1].upper()
                if u == "KOHM":
                    r_scale_to_ohm = 1000.0
                elif u == "OHM":
                    r_scale_to_ohm = 1.0
                continue
            if s.startswith("*NAME_MAP"):
                in_nm = True
                continue
            if in_nm:
                if s.startswith("*PORTS") or s.startswith("*D_NET") or s.startswith("*DEFINE"):
                    in_nm = False
                elif s.startswith("*"):
                    parts = s.split(None, 1)
                    if len(parts) == 2:
                        name_map[parts[0]] = norm(parts[1])
                    continue
            if s.startswith("*D_NET "):
                tok = s.split()[1]
                cur_net = name_map.get(tok, norm(tok))
                in_cap = False
                in_res = False
                r_sum = 0.0
                cg_sum = 0.0
                cc_sum = 0.0
                continue
            if cur_net is None:
                continue
            if s == "*END":
                nets[cur_net] = (
                    r_sum * r_scale_to_ohm,
                    cg_sum * c_scale_to_ff,
                    cc_sum * c_scale_to_ff,
                    (cg_sum + cc_sum) * c_scale_to_ff,
                )
                cur_net = None
                in_cap = False
                in_res = False
                continue
            if s == "*CAP":
                in_cap = True
                in_res = False
                continue
            if s == "*RES":
                in_res = True
                in_cap = False
                continue
            if s.startswith("*CONN"):
                in_cap = False
                in_res = False
                continue
            if in_cap and s[0].isdigit():
                toks = s.split()
                if len(toks) == 3:
                    cg_sum += float(toks[2])
                elif len(toks) == 4:
                    cc_sum += float(toks[3])
            elif in_res and s[0].isdigit():
                toks = s.split()
                if len(toks) >= 4:
                    r_sum += float(toks[3])
    return nets


def stats(pairs, min_ref=0.0):
    xs, ys = [], []
    rels = []
    for ref, test in pairs:
        if ref < min_ref:
            continue
        xs.append(ref)
        ys.append(test)
        rels.append((test - ref) / ref * 100.0)
    n = len(xs)
    if n == 0:
        return {"n": 0}
    mx = sum(xs) / n
    my = sum(ys) / n
    vx = sum((x - mx) ** 2 for x in xs)
    vy = sum((y - my) ** 2 for y in ys)
    cov = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    r = cov / math.sqrt(max(vx * vy, 1e-30))
    rels_s = sorted(rels)
    abs_rels_s = sorted(abs(v) for v in rels)
    ratio_sum = sum(ys) / max(sum(xs), 1e-12)
    return {
        "n": n,
        "pearson_r": round(r, 5),
        "total_ratio": round(ratio_sum, 4),
        "mean_bias_pct": round(sum(rels) / n, 2),
        "median_err_pct": round(rels_s[n // 2], 2),
        "mape_pct": round(sum(abs_rels_s) / n, 2),
        "median_abs_err_pct": round(abs_rels_s[n // 2], 2),
        "p90_abs_err_pct": round(abs_rels_s[int(0.90 * (n - 1))], 2),
        "ref_sum": round(sum(xs), 2),
        "test_sum": round(sum(ys), 2),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref-spef", required=True, type=Path)
    ap.add_argument("--rcx-spef", required=True, type=Path)
    ap.add_argument("--out-json", type=Path, default=None)
    ap.add_argument("--out-csv", type=Path, default=None)
    ap.add_argument("--label", default="")
    args = ap.parse_args()

    ref = parse_spef_summary(args.ref_spef)
    rcx = parse_spef_summary(args.rcx_spef)
    common = sorted(set(ref.keys()) & set(rcx.keys()))

    res = {
        "label": args.label,
        "ref_nets": len(ref),
        "rcx_nets": len(rcx),
        "matched_nets": len(common),
        "C_total_all_ff_ge1": stats([(ref[k][3], rcx[k][3]) for k in common], min_ref=1.0),
        "C_total_sig_ff_ge5": stats([(ref[k][3], rcx[k][3]) for k in common], min_ref=5.0),
        "C_gnd_ff_ge1":       stats([(ref[k][1], rcx[k][1]) for k in common], min_ref=1.0),
        "C_cc_ff_ge1":        stats([(ref[k][2], rcx[k][2]) for k in common], min_ref=1.0),
        "R_total_ohm_ge10":   stats([(ref[k][0], rcx[k][0]) for k in common], min_ref=10.0),
        "R_total_ohm_ge100":  stats([(ref[k][0], rcx[k][0]) for k in common], min_ref=100.0),
    }
    print(f"=== SPEF CORRELATION [{args.label}] matched={len(common)}/{len(ref)} ===")
    for k in ["C_total_all_ff_ge1", "C_total_sig_ff_ge5", "C_gnd_ff_ge1", "C_cc_ff_ge1", "R_total_ohm_ge10", "R_total_ohm_ge100"]:
        d = res[k]
        if d.get("n", 0) > 0:
            print(f"  {k:20s}: n={d['n']:6d} | r={d['pearson_r']:.4f} | sum_ratio={d['total_ratio']:.4f} | med_err={d['median_err_pct']:+6.2f}% | med_|err|={d['median_abs_err_pct']:5.2f}% | P90_|err|={d['p90_abs_err_pct']:5.2f}%")

    if args.out_json:
        args.out_json.parent.mkdir(parents=True, exist_ok=True)
        args.out_json.write_text(json.dumps(res, indent=2))
    if args.out_csv:
        args.out_csv.parent.mkdir(parents=True, exist_ok=True)
        with args.out_csv.open("w") as cf:
            cf.write("net,ref_r_ohm,rcx_r_ohm,ref_cg_ff,rcx_cg_ff,ref_cc_ff,rcx_cc_ff,ref_ctot_ff,rcx_ctot_ff\n")
            for k in common:
                rr, rcg, rcc, rct = ref[k]
                tr, tcg, tcc, tct = rcx[k]
                cf.write(f'"{k}",{rr:.4f},{tr:.4f},{rcg:.4f},{tcg:.4f},{rcc:.4f},{tcc:.4f},{rct:.4f},{tct:.4f}\n')


if __name__ == "__main__":
    main()
