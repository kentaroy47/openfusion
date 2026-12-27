#!/usr/bin/env python3
"""
plot_benchmark.py — Generate clean publication-grade SKY130HD Pure-OSS
Stock vs OpenFusion comparison figure:
  results/sky130_openfusion_benchmark.png
"""
import json
from pathlib import Path
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

BENCH_ROOT = Path(__file__).resolve().parent.parent
RES = BENCH_ROOT / "results"
DATA_PATH = RES / "sky130_benchmark_results.json"


def main() -> None:
    data = json.loads(DATA_PATH.read_text())
    pre = data["prelayout_schematic"]
    post = data["postroute_pex_rc"]

    plt.rcParams.update({
        "font.family": "DejaVu Sans",
        "font.size": 10,
        "axes.titlesize": 11.5,
        "axes.titleweight": "bold",
        "axes.labelsize": 10,
        "axes.edgecolor": "#333333",
        "axes.linewidth": 0.9,
        "xtick.labelsize": 9.5,
        "ytick.labelsize": 9.5,
        "legend.fontsize": 8.5,
    })

    fig, axes = plt.subplots(2, 2, figsize=(14.5, 10.2), dpi=300)
    fig.patch.set_facecolor("white")

    c_stock = "#6C7A89"
    c_of = "#1F6FEB"
    c_stock_si = "#95A5A6"
    c_of_si = "#0E4AA8"
    c_clk = "#D97706"
    c_seq = "#2563EB"
    c_comb = "#64748B"

    # -------------------------------------------------------------------------
    # Panel (a): Effective R2R Fmax (TT 1.80V 25C) — Pre-Layout Schematic vs Post-Route PEX RC
    # -------------------------------------------------------------------------
    ax = axes[0, 0]
    cats = [
        "Ibex\nPre-Layout\n(Buf Schem)",
        "Ibex\nPost-Route PEX\n(Base STA)",
        "Ibex\nPost-Route PEX\n(Miller SI)",
        "CV32E40P\nPre-Layout\n(Buf Schem)",
        "CV32E40P\nPost-Route PEX\n(Base STA)",
        "CV32E40P\nPost-Route PEX\n(Miller SI)",
    ]
    st_fmax = [
        pre["ibex_stock"]["tt_buf_fmax_mhz"],
        post["ibex_stock"]["corners"]["tt"]["base_r2r_fmax_mhz"],
        post["ibex_stock"]["corners"]["tt"]["si_r2r_fmax_mhz"],
        pre["cv32e40p_stock"]["tt_buf_fmax_mhz"],
        post["cv32e40p_stock"]["corners"]["tt"]["base_r2r_fmax_mhz"],
        post["cv32e40p_stock"]["corners"]["tt"]["si_r2r_fmax_mhz"],
    ]
    of_fmax = [
        pre["ibex_openfusion"]["tt_buf_fmax_mhz"],
        post["ibex_openfusion"]["corners"]["tt"]["base_r2r_fmax_mhz"],
        post["ibex_openfusion"]["corners"]["tt"]["si_r2r_fmax_mhz"],
        pre["cv32e40p_openfusion"]["tt_buf_fmax_mhz"],
        post["cv32e40p_openfusion"]["corners"]["tt"]["base_r2r_fmax_mhz"],
        post["cv32e40p_openfusion"]["corners"]["tt"]["si_r2r_fmax_mhz"],
    ]
    x = np.arange(len(cats))
    w = 0.36
    b1 = ax.bar(x - w / 2, st_fmax, w, label="Stock Pure-OSS (Yosys + OpenROAD)", color=c_stock, edgecolor="#333333", linewidth=0.6)
    b2 = ax.bar(x + w / 2, of_fmax, w, label="OpenFusion Pure-OSS", color=c_of, edgecolor="#11387A", linewidth=0.6)
    ax.axvline(2.5, color="#CBD5E1", linestyle="--", linewidth=1.1)
    ymax = max(max(st_fmax), max(of_fmax)) * 1.28
    ax.set_ylim(0, ymax)
    ax.set_ylabel("Effective Reg-to-Reg Fmax (MHz)")
    ax.set_title("(a) Timing Closure: Pre-Layout Schematic vs Post-Route PEX RC (TT 1.80V)")
    ax.set_xticks(x)
    ax.set_xticklabels(cats, fontsize=8.3)
    ax.grid(axis="y", linestyle=":", alpha=0.55)
    ax.set_axisbelow(True)
    ax.legend(loc="upper right", frameon=True, facecolor="white", framealpha=0.92)
    for rect in b1:
        v = rect.get_height()
        ax.text(rect.get_x() + rect.get_width() / 2, v + ymax * 0.015, f"{v:.1f}", ha="center", va="bottom", fontsize=7.8, color="#334155")
    for idx, rect in enumerate(b2):
        v = rect.get_height()
        gain = 100.0 * (v - st_fmax[idx]) / max(st_fmax[idx], 1e-6)
        ax.text(rect.get_x() + rect.get_width() / 2, v + ymax * 0.015, f"{v:.1f}\n(+{gain:.0f}%)", ha="center", va="bottom", fontsize=7.5, fontweight="bold", color="#0E4AA8")

    # -------------------------------------------------------------------------
    # Panel (b): Post-Route PEX RC SS Corner (1.40V -40C) Fmax & Miller SI Impact
    # -------------------------------------------------------------------------
    ax = axes[0, 1]
    cats_b = [
        "Ibex\nTT (1.80V)\nBase vs SI",
        "Ibex\nSS (1.40V)\nBase vs SI",
        "CV32E40P\nTT (1.80V)\nBase vs SI",
        "CV32E40P\nSS (1.40V)\nBase vs SI",
    ]
    st_base_b = [
        post["ibex_stock"]["corners"]["tt"]["base_r2r_fmax_mhz"],
        post["ibex_stock"]["corners"]["ss"]["base_r2r_fmax_mhz"],
        post["cv32e40p_stock"]["corners"]["tt"]["base_r2r_fmax_mhz"],
        post["cv32e40p_stock"]["corners"]["ss"]["base_r2r_fmax_mhz"],
    ]
    st_si_b = [
        post["ibex_stock"]["corners"]["tt"]["si_r2r_fmax_mhz"],
        post["ibex_stock"]["corners"]["ss"]["si_r2r_fmax_mhz"],
        post["cv32e40p_stock"]["corners"]["tt"]["si_r2r_fmax_mhz"],
        post["cv32e40p_stock"]["corners"]["ss"]["si_r2r_fmax_mhz"],
    ]
    of_base_b = [
        post["ibex_openfusion"]["corners"]["tt"]["base_r2r_fmax_mhz"],
        post["ibex_openfusion"]["corners"]["ss"]["base_r2r_fmax_mhz"],
        post["cv32e40p_openfusion"]["corners"]["tt"]["base_r2r_fmax_mhz"],
        post["cv32e40p_openfusion"]["corners"]["ss"]["base_r2r_fmax_mhz"],
    ]
    of_si_b = [
        post["ibex_openfusion"]["corners"]["tt"]["si_r2r_fmax_mhz"],
        post["ibex_openfusion"]["corners"]["ss"]["si_r2r_fmax_mhz"],
        post["cv32e40p_openfusion"]["corners"]["tt"]["si_r2r_fmax_mhz"],
        post["cv32e40p_openfusion"]["corners"]["ss"]["si_r2r_fmax_mhz"],
    ]
    xb = np.arange(len(cats_b))
    wb = 0.19
    ax.bar(xb - 1.5 * wb, st_base_b, wb, label="Stock Base OpenSTA", color="#94A3B8", edgecolor="#333333", linewidth=0.5)
    ax.bar(xb - 0.5 * wb, st_si_b, wb, label="Stock Miller SI (α=0.85)", color="#475569", edgecolor="#333333", linewidth=0.5)
    ax.bar(xb + 0.5 * wb, of_base_b, wb, label="OpenFusion Base OpenSTA", color="#60A5FA", edgecolor="#1E3A8A", linewidth=0.5)
    ax.bar(xb + 1.5 * wb, of_si_b, wb, label="OpenFusion Miller SI (α=0.85)", color="#1D4ED8", edgecolor="#1E3A8A", linewidth=0.5)
    ymax_b = max(max(of_base_b), max(st_base_b)) * 1.28
    ax.set_ylim(0, ymax_b)
    ax.set_ylabel("Post-Route OpenRCX PEX RC Fmax (MHz)")
    ax.set_title("(b) Multi-Corner Post-Route PEX RC: Base OpenSTA vs Miller SI")
    ax.set_xticks(xb)
    ax.set_xticklabels(cats_b, fontsize=8.8)
    ax.grid(axis="y", linestyle=":", alpha=0.55)
    ax.set_axisbelow(True)
    ax.legend(loc="upper right", ncol=2, fontsize=7.8, frameon=True, facecolor="white", framealpha=0.92)
    for i in range(len(cats_b)):
        ax.text(xb[i] - 0.5 * wb, st_si_b[i] + ymax_b * 0.015, f"{st_si_b[i]:.1f}", ha="center", va="bottom", fontsize=7.5, color="#334155")
        ax.text(xb[i] + 1.5 * wb, of_si_b[i] + ymax_b * 0.015, f"{of_si_b[i]:.1f}", ha="center", va="bottom", fontsize=7.6, fontweight="bold", color="#1E3A8A")

    # -------------------------------------------------------------------------
    # Panel (c): Post-Route PEX RC Power Breakdown (TT 1.80V 25C, OpenSTA report_power)
    # -------------------------------------------------------------------------
    ax = axes[1, 0]
    p_labels = ["Ibex\nStock", "Ibex\nOpenFusion", "CV32E40P\nStock", "CV32E40P\nOpenFusion"]
    keys_p = ["ibex_stock", "ibex_openfusion", "cv32e40p_stock", "cv32e40p_openfusion"]
    p_clk = [post[k]["tt_base_power"]["clock_total_mw"] for k in keys_p]
    p_seq = [post[k]["tt_base_power"]["sequential_total_mw"] for k in keys_p]
    p_cmb = [post[k]["tt_base_power"]["combinational_total_mw"] for k in keys_p]
    p_tot = [post[k]["tt_base_power"]["total_total_mw"] for k in keys_p]

    xp = np.arange(len(p_labels))
    wp = 0.52
    ax.bar(xp, p_clk, wp, label="Clock Network", color=c_clk, edgecolor="#333333", linewidth=0.5)
    ax.bar(xp, p_seq, wp, bottom=p_clk, label="Sequential (FFs)", color=c_seq, edgecolor="#333333", linewidth=0.5)
    b_bot = [p_clk[i] + p_seq[i] for i in range(4)]
    ax.bar(xp, p_cmb, wp, bottom=b_bot, label="Combinational Logic", color=c_comb, edgecolor="#333333", linewidth=0.5)
    ax.axvline(1.5, color="#CBD5E1", linestyle="--", linewidth=1.1)
    ymax_p = max(p_tot) * 1.28
    ax.set_ylim(0, ymax_p)
    ax.set_ylabel("Post-Route PEX RC Power at TT 1.80V (mW)")
    ax.set_title("(c) Post-Route PEX RC Power Breakdown (OpenSTA report_power, TT)")
    ax.set_xticks(xp)
    ax.set_xticklabels(p_labels, fontsize=9.2)
    ax.grid(axis="y", linestyle=":", alpha=0.55)
    ax.set_axisbelow(True)
    ax.legend(loc="upper right", frameon=True, facecolor="white", framealpha=0.92)
    for i in range(4):
        clk_seq = p_clk[i] + p_seq[i]
        extra = ""
        if i in (1, 3):
            dtot = 100.0 * (p_tot[i] - p_tot[i - 1]) / max(p_tot[i - 1], 1e-6)
            dcs = 100.0 * (clk_seq - (p_clk[i - 1] + p_seq[i - 1])) / max(p_clk[i - 1] + p_seq[i - 1], 1e-6)
            extra = f"\n({dtot:+.1f}% tot | {dcs:+.0f}% clk+seq)"
        ax.text(
            xp[i], p_tot[i] + ymax_p * 0.015,
            f"{p_tot[i]:.1f} mW{extra}",
            ha="center", va="bottom",
            fontsize=7.8, fontweight=("bold" if i in (1, 3) else "normal"),
            color=("#0E4AA8" if i in (1, 3) else "#334155"),
        )

    # -------------------------------------------------------------------------
    # Panel (d): Physical Efficiency (OpenFusion / Stock Normalized Ratio, lower is better)
    # -------------------------------------------------------------------------
    ax = axes[1, 1]
    metrics = ["Std-Cell\nArea", "Routed\nWirelength", "Clock\nBuffers", "Clock+Seq\nPower"]
    ib_ratios = [
        post["ibex_openfusion"]["std_area_um2"] / post["ibex_stock"]["std_area_um2"],
        post["ibex_openfusion"]["routed_wl_um"] / post["ibex_stock"]["routed_wl_um"],
        post["ibex_openfusion"]["clkbuf"] / max(post["ibex_stock"]["clkbuf"], 1),
        (post["ibex_openfusion"]["tt_base_power"]["clock_total_mw"] + post["ibex_openfusion"]["tt_base_power"]["sequential_total_mw"])
        / max(post["ibex_stock"]["tt_base_power"]["clock_total_mw"] + post["ibex_stock"]["tt_base_power"]["sequential_total_mw"], 1e-6),
    ]
    cv_ratios = [
        post["cv32e40p_openfusion"]["std_area_um2"] / post["cv32e40p_stock"]["std_area_um2"],
        post["cv32e40p_openfusion"]["routed_wl_um"] / post["cv32e40p_stock"]["routed_wl_um"],
        post["cv32e40p_openfusion"]["clkbuf"] / max(post["cv32e40p_stock"]["clkbuf"], 1),
        (post["cv32e40p_openfusion"]["tt_base_power"]["clock_total_mw"] + post["cv32e40p_openfusion"]["tt_base_power"]["sequential_total_mw"])
        / max(post["cv32e40p_stock"]["tt_base_power"]["clock_total_mw"] + post["cv32e40p_stock"]["tt_base_power"]["sequential_total_mw"], 1e-6),
    ]
    xd = np.arange(len(metrics))
    wd = 0.34
    d1 = ax.bar(xd - wd / 2, [r * 100 for r in ib_ratios], wd, label="Ibex RV32IMC (OpenFusion / Stock)", color="#2563EB", edgecolor="#1E3A8A", linewidth=0.6)
    d2 = ax.bar(xd + wd / 2, [r * 100 for r in cv_ratios], wd, label="CV32E40P+FPU (OpenFusion / Stock)", color="#0EA5E9", edgecolor="#0369A1", linewidth=0.6)
    ax.axhline(100.0, color="#DC2626", linestyle="--", linewidth=1.2, label="Stock Baseline (100%)")
    ymax_d = max(125.0, max(max(ib_ratios), max(cv_ratios)) * 125.0)
    ax.set_ylim(0, ymax_d)
    ax.set_ylabel("OpenFusion Relative to Stock Baseline (%)")
    ax.set_title("(d) Post-Route Physical & Power Overhead Reduction (Lower = Better)")
    ax.set_xticks(xd)
    ax.set_xticklabels(metrics, fontsize=9.2)
    ax.grid(axis="y", linestyle=":", alpha=0.55)
    ax.set_axisbelow(True)
    ax.legend(loc="upper right", fontsize=8.0, frameon=True, facecolor="white", framealpha=0.92)
    for rect in d1:
        v = rect.get_height()
        ax.text(rect.get_x() + rect.get_width() / 2, v + 2.0, f"{v:.0f}%\n({v-100:+.0f}%)", ha="center", va="bottom", fontsize=7.8, fontweight="bold", color="#1E3A8A")
    for rect in d2:
        v = rect.get_height()
        ax.text(rect.get_x() + rect.get_width() / 2, v + 2.0, f"{v:.0f}%\n({v-100:+.0f}%)", ha="center", va="bottom", fontsize=7.8, fontweight="bold", color="#0369A1")

    fig.suptitle(
        "100% Pure Open-Source SKY130HD RISC-V Benchmark: Stock Yosys + OpenROAD 26Q2 vs OpenFusion\n"
        "Apache-2.0 SKY130HD PDK | Identical Die & Pin Floorplans | OpenRCX 2.5D Coupled PEX + OpenSTA Base & Miller SI (α=0.85/0.70)",
        fontsize=12.5, fontweight="bold", y=0.985,
    )
    plt.tight_layout(rect=[0.0, 0.01, 1.0, 0.935])
    out_png = RES / "sky130_openfusion_benchmark.png"
    fig.savefig(out_png, dpi=300, bbox_inches="tight", pad_inches=0.2)
    plt.close(fig)
    print("WROTE_CHART:", out_png)


if __name__ == "__main__":
    main()
