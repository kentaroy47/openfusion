# =============================================================================
# ibex_sky130.sdc — SKY130HD Benchmark Timing Constraints for Ibex RV32IMC
#   Target: 100 MHz (10.0 ns period) at TT 1.80V 25C
# =============================================================================

create_clock -name clk_i -period 10.0 [get_ports clk_i]
set_clock_latency     0.50 [get_clocks clk_i]
set_clock_uncertainty -setup 0.25 [get_clocks clk_i]
set_clock_uncertainty -hold  0.10 [get_clocks clk_i]
set_clock_transition  0.15 [get_clocks clk_i]

set_max_transition  0.75 [current_design]
set_max_capacitance 0.25 [current_design]

set_case_analysis 0 [get_ports test_en_i]

set non_clk_inputs [get_ports {rst_ni test_en_i hart_id_i* boot_addr_i* instr_gnt_i instr_rvalid_i instr_rdata_i* instr_err_i data_gnt_i data_rvalid_i data_rdata_i* data_err_i irq_* debug_req_i fetch_enable_i}]
set_input_delay  2.00 -max -clock clk_i $non_clk_inputs
set_input_delay  0.25 -min -clock clk_i $non_clk_inputs
set_output_delay 2.00 -max -clock clk_i [all_outputs]
set_output_delay 0.25 -min -clock clk_i [all_outputs]

set_input_transition 0.15 [all_inputs]
set_load 0.05 [all_outputs]

set_false_path -from [get_ports rst_ni]
