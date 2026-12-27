#!/usr/bin/env python3
"""
prepare_synth_libs.py — Create clean SKY130HD synthesis Liberty variants from
the official Apache-2.0 sky130_fd_sc_hd__tt_025C_1v80.lib:
  1) stock: marks dual-rail lpflow_*, unroutable probe_p_*/probec_p_*, scan FFs
            (sdf*/sedf*), and delay cells (dly*/clkdly*) as dont_use so Stock
            Yosys produces a clean, 100%-routable SKY130HD netlist.
  2) openfusion: additionally marks symmetric clock-tree buffers/inverters
            (clkbuf_*, clkinv_*, clkinvlp_*) as dont_use during combinational
            synthesis so ABC reserves clock cells for CTS and uses low-power
            data buffers/inverters in datapaths.
"""
import argparse
import re
from pathlib import Path

STOCK_EXCLUDE_PATTERNS = [
    r"^sky130_fd_sc_hd__lpflow_",
    r"^sky130_fd_sc_hd__probe_p_",
    r"^sky130_fd_sc_hd__probec_p_",
    r"^sky130_fd_sc_hd__sdf",
    r"^sky130_fd_sc_hd__sedf",
    r"^sky130_fd_sc_hd__dly",
    r"^sky130_fd_sc_hd__clkdly",
    r"^sky130_fd_sc_hd__dlx",
    r"^sky130_fd_sc_hd__dlr",
    r"^sky130_fd_sc_hd__dls",
    r"^sky130_fd_sc_hd__dlb",
]

OF_EXTRA_EXCLUDE_PATTERNS = [
    r"^sky130_fd_sc_hd__clkbuf_",
    r"^sky130_fd_sc_hd__clkinv",
    r"_0$",
]


def filter_liberty(in_lib: Path, out_lib: Path, patterns: list) -> int:
    text = in_lib.read_text(errors="replace")
    compiled = [re.compile(p) for p in patterns]
    cell_rx = re.compile(r'^(\s*cell\s*\(\s*"?([^"\s\)]+)"?\s*\)\s*\{\n)', re.M)
    marked = [0]

    def _repl(m):
        cname = m.group(2)
        if any(rx.search(cname) for rx in compiled):
            marked[0] += 1
            return m.group(1) + "    dont_use : true;\n"
        return m.group(1)

    out_text = cell_rx.sub(_repl, text)
    out_lib.write_text(out_text)
    return marked[0]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--in-lib", required=True, type=Path)
    ap.add_argument("--out-stock", required=True, type=Path)
    ap.add_argument("--out-of", required=True, type=Path)
    args = ap.parse_args()

    n_st = filter_liberty(args.in_lib, args.out_stock, STOCK_EXCLUDE_PATTERNS)
    n_of = filter_liberty(
        args.in_lib, args.out_of, STOCK_EXCLUDE_PATTERNS + OF_EXTRA_EXCLUDE_PATTERNS
    )
    print(f"PREPARE_SYNTH_LIBS: stock_dont_use={n_st} openfusion_dont_use={n_of}")


if __name__ == "__main__":
    main()
