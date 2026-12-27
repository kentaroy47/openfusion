# =============================================================================
# eval_prelayout_sta.tcl — Pre-Layout (Zero-Wire Schematic) OpenSTA Evaluator
#   Evaluates synthesized netlists at TT (1.80V 25C) and SS (1.40V -40C)
#   reporting exact gate count, cell area, FF count, ICG count, critical-path
#   combinational logic depth, R2R & Full WNS/TNS/Fmax, and TT power.
# =============================================================================
set BENCH_ROOT $env(BENCH_ROOT)
set PDK_DIR    "$BENCH_ROOT/pdk/sky130hd"
set NETLIST    $env(NETLIST)
set TOP        $env(TOP)
set SDC_FILE   $env(SDC_FILE)
set CORNER     $env(CORNER)
set LABEL      $env(LABEL)
set OUT_DIR    $env(OUT_DIR)
file mkdir $OUT_DIR

array set lib_map {
    tt sky130_fd_sc_hd__tt_025C_1v80.lib
    ss sky130_fd_sc_hd__ss_n40C_1v40.lib
}

read_liberty "$PDK_DIR/$lib_map($CORNER)"
read_lef "$PDK_DIR/sky130hd.tlef"
read_lef "$PDK_DIR/sky130_fd_sc_hd_merged.lef"
read_verilog $NETLIST
link_design $TOP
read_sdc $SDC_FILE

set clk_period [get_property [lindex [all_clocks] 0] period]

# Full WNS / TNS
set wns_full [worst_slack -max]
set tns_full [total_negative_slack -max]

# R2R WNS / TNS / NVE / Critical-Path Logic Depth
set r2r_paths [find_timing_paths -path_delay max \
    -from [all_registers -clock_pins] -to [all_registers -data_pins] \
    -group_path_count 2000 -slack_max 0.5]
if {[llength $r2r_paths] == 0} {
    set r2r_paths [find_timing_paths -path_delay max \
        -from [all_registers -clock_pins] -to [all_registers -data_pins] \
        -group_path_count 1]
}
set r2r_wns 1e9
set r2r_tns 0.0
set r2r_nve 0
set worst_pe ""
foreach pe $r2r_paths {
    set s [get_property $pe slack]
    if {$s < $r2r_wns} {
        set r2r_wns $s
        set worst_pe $pe
    }
    if {$s < 0.0} {
        set r2r_tns [expr {$r2r_tns + $s}]
        incr r2r_nve
    }
}
if {$r2r_wns > 1e8} { set r2r_wns 0.0 }

# Count combinational logic depth on worst R2R path
set crit_depth 0
set worst_ep "NONE"
if {$worst_pe ne ""} {
    set worst_ep [get_full_name [get_property $worst_pe endpoint]]
    set pts [get_property $worst_pe points]
    set seen_insts {}
    foreach pt $pts {
        set p [get_property $pt pin]
        set pn [get_full_name $p]
        set idx [string last "/" $pn]
        if {$idx > 0} {
            set iname [string range $pn 0 [expr {$idx - 1}]]
            if {[lsearch -exact $seen_insts $iname] < 0} {
                lappend seen_insts $iname
            }
        }
    }
    # Exclude launch & capture registers (and any ICG at start)
    set crit_depth [expr {max(0, [llength $seen_insts] - 2)}]
}

# Effective R2R Fmax (MHz) = 1000 / (period - r2r_wns)
set eff_period [expr {$clk_period - $r2r_wns}]
set fmax_mhz [expr {$eff_period > 0.0 ? 1000.0 / $eff_period : 0.0}]

# Cell counts & area via OpenSTA network
set n_cells 0
set n_ff 0
set n_icg 0
set area_um2 0.0
foreach inst [get_cells -hierarchical *] {
    set ref [get_property $inst ref_name]
    incr n_cells
    set lc [get_lib_cells -quiet */$ref]
    if {[llength $lc] > 0} {
        set a [get_property [lindex $lc 0] area]
        if {[string is double -strict $a]} { set area_um2 [expr {$area_um2 + $a}] }
    }
    if {[regexp {__(df|edf|sdf|sedf)} $ref]} { incr n_ff }
    if {[regexp {__(dlclkp|sdlclkp)_} $ref]} { incr n_icg }
}

if {$CORNER eq "tt"} {
    report_power > "$OUT_DIR/prelayout_${LABEL}_tt_power.rpt"
}
report_checks -path_delay max -fields {slew capacitance input_pin net} -digits 4 -group_path_count 5 > "$OUT_DIR/prelayout_${LABEL}_${CORNER}_paths.rpt"

puts [format "PRELAYOUT_STA(%s/%s): period=%.2fns cells=%d ff=%d icg=%d area=%.1fum2 crit_depth=%d | R2R_WNS=%+.4fns R2R_TNS=%.2fns NVE=%d Fmax=%.2fMHz | Full_WNS=%+.4fns Full_TNS=%.2fns | Worst=%s" \
    $LABEL $CORNER $clk_period $n_cells $n_ff $n_icg $area_um2 $crit_depth \
    $r2r_wns $r2r_tns $r2r_nve $fmax_mhz $wns_full $tns_full $worst_ep]

# Also evaluate Zero-Wire Fanout-Buffered Schematic STA (isolating intrinsic logic delay from raw unbuffered fanout)
foreach pat {sky130_fd_sc_hd__lpflow_* sky130_fd_sc_hd__probe_* sky130_fd_sc_hd__probec_* sky130_fd_sc_hd__sdf* sky130_fd_sc_hd__sedf* sky130_fd_sc_hd__dly* sky130_fd_sc_hd__clkdly*} {
    if {[llength [get_lib_cells -quiet */$pat]] > 0} { set_dont_use $pat }
}
initialize_floorplan -utilization 40 -aspect_ratio 1 -core_space 10 -site unithd
source "$PDK_DIR/sky130hd.tracks"
catch {repair_design -max_utilization 95}
set bwns_full [worst_slack -max]
set btns_full [total_negative_slack -max]
set br2r [find_timing_paths -path_delay max -from [all_registers -clock_pins] -to [all_registers -data_pins] -group_path_count 2000 -slack_max 0.5]
if {[llength $br2r] == 0} {
    set br2r [find_timing_paths -path_delay max -from [all_registers -clock_pins] -to [all_registers -data_pins] -group_path_count 1]
}
set br2r_wns 1e9; set br2r_tns 0.0; set br2r_nve 0; set bwpe ""
foreach pe $br2r {
    set s [get_property $pe slack]
    if {$s < $br2r_wns} { set br2r_wns $s; set bwpe $pe }
    if {$s < 0.0} { set br2r_tns [expr {$br2r_tns + $s}]; incr br2r_nve }
}
if {$br2r_wns > 1e8} { set br2r_wns 0.0 }
set bdepth 0
if {$bwpe ne ""} {
    set seen_b {}
    foreach pt [get_property $bwpe points] {
        set pn [get_full_name [get_property $pt pin]]
        set idx [string last "/" $pn]
        if {$idx > 0} {
            set iname [string range $pn 0 [expr {$idx - 1}]]
            if {[lsearch -exact $seen_b $iname] < 0} { lappend seen_b $iname }
        }
    }
    set bdepth [expr {max(0, [llength $seen_b] - 2)}]
}
set bfmax [expr {($clk_period - $br2r_wns) > 0.0 ? 1000.0 / ($clk_period - $br2r_wns) : 0.0}]
puts [format "PRELAYOUT_STA_BUF(%s/%s): period=%.2fns crit_depth=%d | R2R_WNS=%+.4fns R2R_TNS=%.2fns NVE=%d Fmax=%.2fMHz | Full_WNS=%+.4fns Full_TNS=%.2fns" \
    $LABEL $CORNER $clk_period $bdepth $br2r_wns $br2r_tns $br2r_nve $bfmax $bwns_full $btns_full]
exit
