SHELL := /usr/bin/env bash
.PHONY: setup test verify-sat synth-ibex synth-cv32 pnr-ibex pnr-cv32 bench-sky130 audit clean

setup:
	@bash benchmarks/sky130hd/scripts/setup_sky130hd.sh

verify-sat:
	@cd benchmarks/sky130hd && bash scripts/verify_passes_sat.sh

synth-ibex:
	@cd benchmarks/sky130hd && bash scripts/run_synth.sh ibex stock && bash scripts/run_synth.sh ibex openfusion

synth-cv32:
	@cd benchmarks/sky130hd && bash scripts/run_synth.sh cv32e40p stock && bash scripts/run_synth.sh cv32e40p openfusion

pnr-ibex:
	@cd benchmarks/sky130hd && bash scripts/run_pnr.sh ibex stock && bash scripts/run_pnr.sh ibex openfusion

pnr-cv32:
	@cd benchmarks/sky130hd && bash scripts/run_pnr.sh cv32e40p stock && bash scripts/run_pnr.sh cv32e40p openfusion

bench-sky130: synth-ibex pnr-ibex synth-cv32 pnr-cv32
	@cd benchmarks/sky130hd && python3 scripts/collect_results.py && python3 scripts/plot_benchmark.py

audit:
	@bash scripts/audit_public_release.sh

test:
	@python3 -B -m unittest discover -s tests -v

clean:
	@rm -rf benchmarks/sky130hd/work
