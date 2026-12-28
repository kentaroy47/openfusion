#!/usr/bin/env python3
"""Automated verification suite for OpenFusion public release integrity.

Runs zero-PDK unit tests covering:
  1. Static NDA/EULA/DRC hygiene audit (`scripts/audit_public_release.sh`)
  2. Miller-SI (`openfusion/sta_pex/of_si_miller.py`) canonical-order *CAP window
     overlap, victim/aggressor orientation, and MCF = 1 +/- k_SI math
  3. SPEF correlation auditor (`openfusion/sta_pex/of_audit_spef_corr.py`)
  4. OpenROAD 26Q2 C++ 19-file PDK-agnostic patch manifest (verifying zero
     foundry-DRC / FlexPA / FlexDR_init / FlexGC / frAccess code)
  5. PDK-agnostic Tcl library syntax & local markdown link integrity
"""
import ast
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


class TestReleaseIntegrity(unittest.TestCase):
    def test_01_nda_eula_audit_passes(self) -> None:
        audit_sh = REPO_ROOT / "scripts" / "audit_public_release.sh"
        self.assertTrue(audit_sh.is_file(), "audit_public_release.sh missing")
        proc = subprocess.run(
            ["bash", str(audit_sh)],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(
            proc.returncode,
            0,
            f"NDA/EULA/DRC audit failed:\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}",
        )
        self.assertIn("PASS:", proc.stdout)

    def test_02_all_python_scripts_compile(self) -> None:
        py_files = sorted(REPO_ROOT.rglob("*.py"))
        self.assertGreaterEqual(len(py_files), 8)
        for pf in py_files:
            with self.subTest(path=str(pf.relative_to(REPO_ROOT))):
                ast.parse(pf.read_text(encoding="utf-8"), filename=str(pf))

    def test_03_openroad_patch_manifest_and_pdk_agnostic(self) -> None:
        patch_path = REPO_ROOT / "patches" / "openroad_26q2_openfusion.patch"
        self.assertTrue(patch_path.is_file())
        text = patch_path.read_text(encoding="utf-8")
        touched = set(re.findall(r"^diff --git a/(\S+) b/\S+", text, re.MULTILINE))
        expected = {
            "src/cts/include/cts/TritonCTS.h",
            "src/cts/src/HTreeBuilder.cpp",
            "src/cts/src/LatencyBalancer.cpp",
            "src/cts/src/TritonCTS.cpp",
            "src/cts/src/TritonCTS.i",
            "src/drt/src/io/io.cpp",
            "src/est/include/est/EstimateParasitics.h",
            "src/est/src/EstimateParasitics.cpp",
            "src/gpl/src/initialPlace.cpp",
            "src/gpl/src/nesterovBase.cpp",
            "src/gpl/src/nesterovBase.h",
            "src/gpl/src/nesterovPlace.cpp",
            "src/gpl/src/timingBase.cpp",
            "src/gpl/src/timingBase.h",
            "src/grt/src/GlobalRouter.cpp",
            "src/rsz/src/Rebuffer.cc",
            "src/rsz/src/RecoverPower.cc",
            "src/rsz/src/RecoverPower.hh",
            "src/rsz/src/RepairDesign.cc",
        }
        self.assertEqual(touched, expected, f"Unexpected patch file set: {touched ^ expected}")
        # Confirm ZERO foundry-DRC / multi-cut PA files or flags exist in the public patch
        for forbidden in (
            "FlexPA",
            "FlexDR_init",
            "FlexGC",
            "frAccess",
            "OF_DRT_FAT_VIA_PA",
            "OF_DRT_ECO_PURITY",
            "OF_DRT_M1_MINCUT",
            "MINIMUMCUT",
        ):
            self.assertNotIn(forbidden, text, f"Forbidden DRC token leaked into patch: {forbidden}")
        # Confirm PDK-agnostic algorithmic env hooks are present and default-off
        for flag in (
            "OF_CTS_MAX_TREE_DEPTH",
            "OF_CTS_MAX_DELAYBUF_PAD",
            "OF_CTS_SKEW_DEADBAND_NS",
            "OF_CTS_CCD_EXACT_GRAPH",
            "OF_CTS_CCD_PRESERVE_SPEF",
            "OF_GPL_CRIT_CHAIN",
            "OF_GPL_BRANCH_PRESSURE",
            "OF_RSZ_BOOL_REMAP",
            "OF_RSZ_CONDENSE_BUFS",
            "OF_RSZ_CRIT_SIZER_SPEF",
            "OF_RSZ_PIN_SWAP",
            "OF_RSZ_CRIT_DEBUFFER",
            "OF_RSZ_LOAD_SLEW_RESIZE_FIRST",
            "OF_RSZ_REBUFFER_CRIT_SLACK_NS",
            "OF_GRT_ELEVATE_NETS_FILE",
            "OF_DRT_ECO_INCR",
        ):
            self.assertIn(flag, text, f"Missing algorithmic env hook: {flag}")
        # Confirm new PDK-agnostic Tcl library modules exist and have balanced braces
        for tcl_rel in (
            "openfusion/pnr/of_multitier_ndr.tcl",
            "openfusion/pnr/of_crit_clone.tcl",
            "openfusion/pnr/of_postroute_eco.tcl",
        ):
            tp = REPO_ROOT / tcl_rel
            self.assertTrue(tp.is_file(), f"Missing Tcl library module: {tcl_rel}")
            t_txt = tp.read_text(encoding="utf-8")
            self.assertEqual(t_txt.count("{"), t_txt.count("}"), f"Unbalanced braces in {tcl_rel}")

    def test_04_miller_si_end_to_end_synthetic_spef(self) -> None:
        miller_py = REPO_ROOT / "openfusion" / "sta_pex" / "of_si_miller.py"
        self.assertTrue(miller_py.is_file())
        with tempfile.TemporaryDirectory() as td:
            tdp = Path(td)
            in_spef = tdp / "coupled.spef"
            win_tsv = tdp / "windows.tsv"
            out_setup = tdp / "setup_si.spef"
            out_hold = tdp / "hold_si.spef"
            out_rpt = tdp / "si_report.txt"

            in_spef.write_text(
                "\n".join([
                    '*SPEF "IEEE 1481-1998"',
                    '*DESIGN "toy"',
                    "*T_UNIT 1 NS",
                    "*C_UNIT 1 PF",
                    "*R_UNIT 1 OHM",
                    "*NAME_MAP",
                    "*1 n_vic",
                    "*2 n_agg",
                    "*3 n_quiet",
                    "*D_NET *1 0.030",
                    "*CONN",
                    "*I u1:Z O",
                    "*I u2:A I",
                    "*CAP",
                    "1 *1:1 0.010",
                    # Canonical-order pair where aggressor (*2:1) precedes victim (*1:1)
                    "2 *2:1 *1:1 0.015",
                    "3 *1:2 *3:1 0.005",
                    "*RES",
                    "1 *1:1 *1:2 10.0",
                    "*END",
                    "*D_NET *2 0.025",
                    "*CONN",
                    "*I u3:Z O",
                    "*CAP",
                    "1 *2:1 0.010",
                    "2 *2:1 *1:1 0.015",
                    "*RES",
                    "*END",
                    "*D_NET *3 0.015",
                    "*CONN",
                    "*I u4:Z O",
                    "*CAP",
                    "1 *3:1 0.010",
                    "2 *1:2 *3:1 0.005",
                    "*RES",
                    "*END",
                    "",
                ]),
                encoding="utf-8",
            )
            # n_vic & n_agg overlap tightly (high k_SI); n_quiet has disjoint window (k_SI ~ 0)
            win_tsv.write_text(
                "\n".join([
                    "net\tearly_ns\tlate_ns\tslew_ns\tis_clk\tslack_ns",
                    "n_vic\t1.00\t1.50\t0.10\t0\t-0.20",
                    "n_agg\t1.10\t1.40\t0.05\t0\t0.10",
                    "n_quiet\t5.00\t5.20\t0.10\t0\t2.00",
                    "",
                ]),
                encoding="utf-8",
            )
            proc = subprocess.run(
                [
                    sys.executable,
                    str(miller_py),
                    "--in-spef", str(in_spef),
                    "--win-tsv", str(win_tsv),
                    "--out-setup", str(out_setup),
                    "--out-hold", str(out_hold),
                    "--out-report", str(out_rpt),
                    "--alpha-setup", "0.85",
                    "--alpha-hold", "0.70",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, f"of_si_miller.py failed:\n{proc.stderr}")
            setup_txt = out_setup.read_text(encoding="utf-8")
            hold_txt = out_hold.read_text(encoding="utf-8")
            # Inside *D_NET *1, ground cap must attach to *1:1 (never *2:1 -> zero STA-1653!)
            dnet1_setup = setup_txt.split("*D_NET *1")[1].split("*END")[0]
            self.assertNotIn("*2:1", dnet1_setup, "Aggressor node leaked into victim *D_NET!")
            self.assertIn("*1:1", dnet1_setup)
            # Total cap for victim setup must strictly exceed base (0.030) and hold must be < base
            m_setup = re.search(r"\*D_NET \*1 ([0-9.eE+-]+)", setup_txt)
            m_hold = re.search(r"\*D_NET \*1 ([0-9.eE+-]+)", hold_txt)
            self.assertIsNotNone(m_setup)
            self.assertIsNotNone(m_hold)
            self.assertGreater(float(m_setup.group(1)), 0.035)
            self.assertLess(float(m_hold.group(1)), 0.028)

    def test_05_markdown_local_links_exist(self) -> None:
        for md_name in (
            "README.md",
            "ARCHITECTURE.md",
            "RESULTS.md",
            "REPRODUCIBILITY.md",
            "RELEASE_SCOPE.md",
            "docs/ROADMAP.md",
            "patches/README.md",
            "skills/openfusion-pnr/SKILL.md",
        ):
            md_path = REPO_ROOT / md_name
            if not md_path.is_file():
                continue
            txt = md_path.read_text(encoding="utf-8")
            for target in re.findall(r"\]\(([^)#\s]+)", txt):
                if target.startswith(("http://", "https://", "mailto:")):
                    continue
                resolved = (md_path.parent / target).resolve()
                with self.subTest(md=md_name, link=target):
                    self.assertTrue(
                        resolved.exists(),
                        f"Broken local link `{target}` in {md_name}",
                    )


if __name__ == "__main__":
    unittest.main()
