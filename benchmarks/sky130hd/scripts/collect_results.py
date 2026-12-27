#!/usr/bin/env python3
"""
collect_results.py — Parse all SKY130HD Pure-OSS Synthesis (Pre-Layout Schematic)
and Post-Route OpenRCX PEX RC (Base OpenSTA + Miller SI) logs into structured
JSON and CSV tables under benchmarks/sky130hd/results/.
"""
import csv
import json
import re
from pathlib import Path

BENCH_ROOT = Path(__file__).resolve().parent.parent
WORK = BENCH_ROOT / "work"
RES = BENCH_ROOT / "results"
RES.mkdir(parents=True, exist_ok=True)


def parse_power_rpt(path: Path) -> dict:
    out = {}
    if not path.exists():
        return out
    for line in path.read_text(errors="replace").splitlines():
        m = re.match(
            r"^(Sequential|Combinational|Clock|Macro|Pad|Total)\s+"
            r"([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)",
            line.strip(),
        )
        if m:
            grp = m.group(1).lower()
            out[grp + "_internal_mw"] = round(float(m.group(2)) * 1e3, 4)
            out[grp + "_switching_mw"] = round(float(m.group(3)) * 1e3, 4)
            out[grp + "_leakage_uw"] = round(float(m.group(4)) * 1e6, 4)
            out[grp + "_total_mw"] = round(float(m.group(5)) * 1e3, 4)
    return out


def parse_synth_wall(synth_dir: Path) -> float:
    wf = synth_dir / "wall_time.txt"
    if wf.exists():
        m = re.search(r"SYNTH_WALL_TIME_S=([0-9.]+)", wf.read_text())
        if m:
            return float(m.group(1))
    tf = synth_dir / "time_total.txt"
    if tf.exists():
        m = re.search(r"Elapsed.*:\s*([0-9]+):([0-9.]+)", tf.read_text())
        if m:
            return round(int(m.group(1)) * 60.0 + float(m.group(2)), 2)
    return 0.0


def parse_prelayout(label: str, synth_dir: Path) -> dict:
    sta_dir = WORK / "synth" / "prelayout_sta_final"
    rec = {"label": label, "synth_wall_s": parse_synth_wall(synth_dir)}
    for c in ("tt", "ss"):
        log = sta_dir / f"{label}_{c}.log"
        if not log.exists():
            continue
        txt = log.read_text(errors="replace")
        m = re.search(
            r"PRELAYOUT_STA\([^)]+\):\s*period=([0-9.]+)ns\s+cells=(\d+)\s+ff=(\d+)\s+icg=(\d+)\s+"
            r"area=([0-9.]+)um2\s+crit_depth=(\d+)\s*\|\s*R2R_WNS=([+-]?[0-9.]+)ns\s+"
            r"R2R_TNS=([+-]?[0-9.]+)ns\s+NVE=(\d+)\s+Fmax=([0-9.]+)MHz\s*\|\s*"
            r"Full_WNS=([+-]?[0-9.]+)ns\s+Full_TNS=([+-]?[0-9.]+)ns",
            txt,
        )
        if m:
            rec["clock_period_ns"] = float(m.group(1))
            rec["cells"] = int(m.group(2))
            rec["ff"] = int(m.group(3))
            rec["icg"] = int(m.group(4))
            rec["area_um2"] = float(m.group(5))
            rec[f"{c}_raw_crit_depth"] = int(m.group(6))
            rec[f"{c}_raw_r2r_wns_ns"] = float(m.group(7))
            rec[f"{c}_raw_r2r_tns_ns"] = float(m.group(8))
            rec[f"{c}_raw_r2r_nve"] = int(m.group(9))
            rec[f"{c}_raw_fmax_mhz"] = float(m.group(10))
            rec[f"{c}_raw_full_wns_ns"] = float(m.group(11))
            rec[f"{c}_raw_full_tns_ns"] = float(m.group(12))
        mb = re.search(
            r"PRELAYOUT_STA_BUF\([^)]+\):\s*period=([0-9.]+)ns\s+crit_depth=(\d+)\s*\|\s*"
            r"R2R_WNS=([+-]?[0-9.]+)ns\s+R2R_TNS=([+-]?[0-9.]+)ns\s+NVE=(\d+)\s+"
            r"Fmax=([0-9.]+)MHz\s*\|\s*Full_WNS=([+-]?[0-9.]+)ns\s+Full_TNS=([+-]?[0-9.]+)ns",
            txt,
        )
        if mb:
            rec[f"{c}_buf_crit_depth"] = int(mb.group(2))
            rec[f"{c}_buf_r2r_wns_ns"] = float(mb.group(3))
            rec[f"{c}_buf_r2r_tns_ns"] = float(mb.group(4))
            rec[f"{c}_buf_r2r_nve"] = int(mb.group(5))
            rec[f"{c}_buf_fmax_mhz"] = float(mb.group(6))
            rec[f"{c}_buf_full_wns_ns"] = float(mb.group(7))
            rec[f"{c}_buf_full_tns_ns"] = float(mb.group(8))
    rec["tt_power"] = parse_power_rpt(sta_dir / f"prelayout_{label}_tt_power.rpt")
    return rec


def parse_postroute(design: str, mode: str, period_ns: float) -> dict:
    pnr_dir = WORK / "pnr" / f"{design}_{mode}"
    pex_dir = pnr_dir / "pex_sta"
    rec = {"design": design, "mode": mode, "clock_period_ns": period_ns}

    # Combine openroad.log (plus any checkpoint resume log if present)
    or_txt = ""
    for fn in ("openroad.log", "openroad_resume.log"):
        p = pnr_dir / fn
        if p.exists():
            or_txt += "\n" + p.read_text(errors="replace")

    drvs = re.findall(r"OPENROAD_DRVS=(\d+)", or_txt)
    if drvs:
        rec["drvs"] = int(drvs[-1])

    # OpenFusion C++ instrumentation metrics
    m_ccd = re.search(
        r"(?:OpenFusion|OF) Native C\+\+ CCD Useful Skew:.*?domains=(\d+)\s+shifted_nodes=(\d+)\s+bufs=(\d+).*?"
        r"R2R_WNS\s+([+-]?[0-9.]+)\s+->\s+quant\s+([+-]?[0-9.]+)\s+/\s+live\s+([+-]?[0-9.]+)\s+ns\s+\(delta\s+([+-]?[0-9.]+)\s+ns\)",
        or_txt,
    )
    if m_ccd:
        rec["of_ccd"] = {
            "domains": int(m_ccd.group(1)),
            "shifted_nodes": int(m_ccd.group(2)),
            "bufs": int(m_ccd.group(3)),
            "r2r_before_ns": float(m_ccd.group(4)),
            "r2r_live_after_ns": float(m_ccd.group(6)),
            "delta_ns": float(m_ccd.group(7)),
        }

    m_clk_ds = re.search(r"OF_SKY130_DOWNSIZE_CLKBUFS:\s*resized=(\d+)\s+total_clkbuf_drive\s+(\d+)\s*->\s*(\d+)", or_txt)
    if m_clk_ds:
        rec["sky130_clkbuf_downsize"] = {
            "resized": int(m_clk_ds.group(1)),
            "drive_before": int(m_clk_ds.group(2)),
            "drive_after": int(m_clk_ds.group(3)),
        }

    # Physical summary from OpenRCX / PEX
    for fn in ("pex_sta_tt.log", "rcx_extract.log"):
        p = pex_dir / fn
        if p.exists():
            t = p.read_text(errors="replace")
            mp = re.search(
                r"OF_PHYS_SUMMARY\s+std_cells=(\d+)\s+ff=(\d+)\s+icg=(\d+)\s+clkbuf=(\d+)\s+"
                r"std_area_um2=([0-9.]+)\s+core_area_um2=([0-9.]+)\s+die_area_um2=([0-9.]+)\s+"
                r"util_pct=([0-9.]+)\s+routed_wl_um=([0-9.]+)",
                t,
            )
            if mp:
                rec["std_cells"] = int(mp.group(1))
                rec["ff"] = int(mp.group(2))
                rec["icg"] = int(mp.group(3))
                rec["clkbuf"] = int(mp.group(4))
                rec["std_area_um2"] = float(mp.group(5))
                rec["core_area_um2"] = float(mp.group(6))
                rec["die_area_um2"] = float(mp.group(7))
                rec["util_pct"] = float(mp.group(8))
                rec["routed_wl_um"] = float(mp.group(9))
                rec["routed_wl_m"] = round(float(mp.group(9)) / 1e6, 4)
                break

    # Multi-corner PEX RC STA (Base + Miller SI)
    rec["corners"] = {}
    for c in ("tt", "ss", "ff"):
        p = pex_dir / f"pex_sta_{c}.log"
        if not p.exists():
            continue
        t = p.read_text(errors="replace")
        cd = {}
        ms = re.search(r"OF_SI_MILLER_SUMMARY:\s*(\{.*\})", t)
        if ms:
            cd["miller_si_summary"] = json.loads(ms.group(1))
        mt = re.search(
            r"OF_PEX_STA\([^)]+\):.*?\|\s*Base_R2R=([+-]?[0-9.]+)\s+ns\s+\(TNS=([+-]?[0-9.]+)\s+NVE=(\d+)\)\s*->\s*"
            r"SI_R2R=([+-]?[0-9.]+)\s+ns\s+\(TNS=([+-]?[0-9.]+)\s+NVE=(\d+),\s*dSI=([+-]?[0-9.]+)\s+ns\)\s*\|\s*"
            r"Base_Full=([+-]?[0-9.]+)\s+ns\s+\(TNS=([+-]?[0-9.]+)\)\s*->\s*"
            r"SI_Full=([+-]?[0-9.]+)\s+ns\s+\(TNS=([+-]?[0-9.]+)\)",
            t,
        )
        if mt:
            br2r = float(mt.group(1))
            sr2r = float(mt.group(4))
            cd.update(
                {
                    "base_r2r_wns_ns": br2r,
                    "base_r2r_tns_ns": float(mt.group(2)),
                    "base_r2r_nve": int(mt.group(3)),
                    "si_r2r_wns_ns": sr2r,
                    "si_r2r_tns_ns": float(mt.group(5)),
                    "si_r2r_nve": int(mt.group(6)),
                    "delta_si_r2r_ns": float(mt.group(7)),
                    "base_full_wns_ns": float(mt.group(8)),
                    "base_full_tns_ns": float(mt.group(9)),
                    "si_full_wns_ns": float(mt.group(10)),
                    "si_full_tns_ns": float(mt.group(11)),
                }
            )
            if c in ("tt", "ss"):
                cd["base_r2r_fmax_mhz"] = round(1000.0 / (period_ns - br2r), 2)
                cd["si_r2r_fmax_mhz"] = round(1000.0 / (period_ns - sr2r), 2)
        rec["corners"][c] = cd

    rec["tt_base_power"] = parse_power_rpt(pex_dir / "of_sta_tt_base_power.rpt")
    rec["tt_si_power"] = parse_power_rpt(pex_dir / "of_sta_tt_si_power.rpt")
    return rec


def main() -> None:
    specs = [
        ("ibex", "stock", 10.0),
        ("ibex", "openfusion", 10.0),
        ("cv32e40p", "stock", 15.0),
        ("cv32e40p", "openfusion", 15.0),
    ]
    data = {"prelayout_schematic": {}, "postroute_pex_rc": {}}
    for des, mode, per in specs:
        key = f"{des}_{mode}"
        data["prelayout_schematic"][key] = parse_prelayout(key, WORK / "synth" / key)
        data["postroute_pex_rc"][key] = parse_postroute(des, mode, per)

    (RES / "sky130_benchmark_results.json").write_text(json.dumps(data, indent=2))

    # Write Synthesis Pre-Layout CSV
    with (RES / "sky130_synthesis_prelayout.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow([
            "Design", "Flow", "Period_ns", "Cells", "Area_um2", "FFs", "ICGs",
            "Synth_Wall_s", "TT_Raw_Depth", "TT_Raw_R2R_WNS_ns", "TT_Raw_Fmax_MHz",
            "TT_Buf_Depth", "TT_Buf_R2R_WNS_ns", "TT_Buf_Fmax_MHz",
            "SS_Raw_R2R_WNS_ns", "SS_Buf_R2R_WNS_ns", "SS_Buf_Fmax_MHz",
            "TT_Power_Total_mW", "TT_Power_Seq_mW", "TT_Power_Comb_mW", "TT_Power_Clk_mW",
        ])
        for des, mode, _ in specs:
            r = data["prelayout_schematic"][f"{des}_{mode}"]
            pw = r.get("tt_power", {})
            w.writerow([
                des, mode, r.get("clock_period_ns", ""), r.get("cells", ""), r.get("area_um2", ""),
                r.get("ff", ""), r.get("icg", ""), r.get("synth_wall_s", ""),
                r.get("tt_raw_crit_depth", ""), r.get("tt_raw_r2r_wns_ns", ""), r.get("tt_raw_fmax_mhz", ""),
                r.get("tt_buf_crit_depth", ""), r.get("tt_buf_r2r_wns_ns", ""), r.get("tt_buf_fmax_mhz", ""),
                r.get("ss_raw_r2r_wns_ns", ""), r.get("ss_buf_r2r_wns_ns", ""), r.get("ss_buf_fmax_mhz", ""),
                pw.get("total_total_mw", ""), pw.get("sequential_total_mw", ""),
                pw.get("combinational_total_mw", ""), pw.get("clock_total_mw", ""),
            ])

    # Write Post-Route PEX RC CSV
    with (RES / "sky130_postroute_pex_rc.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow([
            "Design", "Flow", "Period_ns", "DRVs", "Std_Cells", "Std_Area_um2", "Util_pct",
            "FFs", "ICGs", "ClkBufs", "Routed_WL_m",
            "TT_Base_R2R_WNS_ns", "TT_Base_Fmax_MHz", "TT_SI_R2R_WNS_ns", "TT_SI_Fmax_MHz", "TT_dSI_ns",
            "SS_Base_R2R_WNS_ns", "SS_Base_Fmax_MHz", "SS_SI_R2R_WNS_ns", "SS_SI_Fmax_MHz", "SS_dSI_ns",
            "FF_Base_Hold_WNS_ns", "FF_SI_Hold_WNS_ns",
            "TT_Power_Total_mW", "TT_Power_Clk_mW", "TT_Power_Seq_mW", "TT_Power_Comb_mW",
            "TT_SI_Power_Total_mW",
        ])
        for des, mode, _ in specs:
            r = data["postroute_pex_rc"][f"{des}_{mode}"]
            tt = r.get("corners", {}).get("tt", {})
            ss = r.get("corners", {}).get("ss", {})
            ff = r.get("corners", {}).get("ff", {})
            pw = r.get("tt_base_power", {})
            pw_si = r.get("tt_si_power", {})
            w.writerow([
                des, mode, r.get("clock_period_ns", ""), r.get("drvs", ""),
                r.get("std_cells", ""), r.get("std_area_um2", ""), r.get("util_pct", ""),
                r.get("ff", ""), r.get("icg", ""), r.get("clkbuf", ""), r.get("routed_wl_m", ""),
                tt.get("base_r2r_wns_ns", ""), tt.get("base_r2r_fmax_mhz", ""),
                tt.get("si_r2r_wns_ns", ""), tt.get("si_r2r_fmax_mhz", ""), tt.get("delta_si_r2r_ns", ""),
                ss.get("base_r2r_wns_ns", ""), ss.get("base_r2r_fmax_mhz", ""),
                ss.get("si_r2r_wns_ns", ""), ss.get("si_r2r_fmax_mhz", ""), ss.get("delta_si_r2r_ns", ""),
                ff.get("base_r2r_wns_ns", ""), ff.get("si_r2r_wns_ns", ""),
                pw.get("total_total_mw", ""), pw.get("clock_total_mw", ""),
                pw.get("sequential_total_mw", ""), pw.get("combinational_total_mw", ""),
                pw_si.get("total_total_mw", ""),
            ])

    print("COLLECTED_RESULTS_JSON:", RES / "sky130_benchmark_results.json")
    print(json.dumps(data, indent=2))


if __name__ == "__main__":
    main()
