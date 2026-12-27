# =============================================================================
# run_pnr_sky130.tcl — 100% Pure-OSS SKY130HD End-to-End OpenROAD 26Q2 PnR Flow
#   Supports BOTH:
#     MODE=stock      : Stock OpenROAD 26Q2 (all OF_* C++ env vars unset)
#     MODE=openfusion : OpenFusion + OpenROAD 26Q2 Extensions
#                       (Native C++ LatencyBalancer + Useful-Skew CCD +
#                        All-Cone Power Recovery + SKY130HD Spatial ICG +
#                        Post-CTS clkbuf Downsizing + Serial Buffer Clean)
#
#   Both legs share IDENTICAL die/core dimensions and fixed I/O pin placement!
# =============================================================================
set BENCH_ROOT $env(BENCH_ROOT)
set REPO_ROOT  [file normalize "$BENCH_ROOT/../.."]
if {[info exists env(REPO_ROOT)] && $env(REPO_ROOT) ne ""} {
    set REPO_ROOT $env(REPO_ROOT)
}
set PDK_DIR    "$BENCH_ROOT/pdk/sky130hd"
set OF_PNR_DIR "$REPO_ROOT/openfusion/pnr"

set TOP        $env(TOP)
set NETLIST_V  $env(NETLIST_V)
set SDC_FILE   $env(SDC_FILE)
set OUT_DIR    $env(OUT_DIR)
set MODE       $env(MODE)       ;# "stock" or "openfusion"
set DIE_W      $env(DIE_W)
set DIE_H      $env(DIE_H)
set CORE_M     10.0; if {[info exists env(CORE_MARGIN)]} { set CORE_M $env(CORE_MARGIN) }
set GP_DENS    0.60; if {[info exists env(GP_DENS)]}     { set GP_DENS $env(GP_DENS) }
set MAX_UTIL   85;   if {[info exists env(MAX_UTIL)]}    { set MAX_UTIL $env(MAX_UTIL) }
set PIN_TCL    "";   if {[info exists env(PIN_TCL)]}     { set PIN_TCL $env(PIN_TCL) }
set WRITE_PINS "";   if {[info exists env(WRITE_PINS)]}  { set WRITE_PINS $env(WRITE_PINS) }
set THREADS    8;    if {[info exists env(THREADS)]}     { set THREADS $env(THREADS) }

set_thread_count $THREADS
file mkdir $OUT_DIR
cd $OUT_DIR

set is_of [expr {$MODE eq "openfusion"}]
if {$is_of} {
    source "$OF_PNR_DIR/odb_openfusion.tcl"
}

proc log_stage {name t0} {
    set dt [expr {[clock seconds] - $t0}]
    puts "STAGE_TIME ${name} ${dt}s"
    flush stdout
    return [clock seconds]
}

proc sky130_apply_dont_use {is_of} {
    # Always block dual-rail lpflow, unroutable probes, scan FFs, and delay cells
    set base_du {
        sky130_fd_sc_hd__lpflow_*
        sky130_fd_sc_hd__probe_p_*
        sky130_fd_sc_hd__probec_p_*
        sky130_fd_sc_hd__sdf*
        sky130_fd_sc_hd__sedf*
        sky130_fd_sc_hd__dly*
        sky130_fd_sc_hd__clkdly*
        sky130_fd_sc_hd__dlx*
        sky130_fd_sc_hd__dlr*
        sky130_fd_sc_hd__dls*
        sky130_fd_sc_hd__dlb*
    }
    foreach pat $base_du {
        if {[llength [get_lib_cells -quiet */$pat]] > 0} {
            set_dont_use $pat
        }
    }
    if {$is_of} {
        foreach pat {sky130_fd_sc_hd__clkbuf_* sky130_fd_sc_hd__clkinv* sky130_fd_sc_hd__*_0} {
            if {[llength [get_lib_cells -quiet */$pat]] > 0} {
                set_dont_use $pat
            }
        }
    }
}

proc sky130_unlock_cts_bufs {} {
    foreach cb {
        sky130_fd_sc_hd__clkbuf_1 sky130_fd_sc_hd__clkbuf_2
        sky130_fd_sc_hd__clkbuf_4 sky130_fd_sc_hd__clkbuf_8
        sky130_fd_sc_hd__clkbuf_16
    } {
        if {[llength [get_lib_cells -quiet */$cb]] > 0} {
            unset_dont_use $cb
        }
    }
}

proc sky130_unlock_hold_dly {} {
    foreach dc {
        sky130_fd_sc_hd__dlygate4sd1_1 sky130_fd_sc_hd__dlygate4sd2_1
        sky130_fd_sc_hd__dlygate4sd3_1
    } {
        if {[llength [get_lib_cells -quiet */$dc]] > 0} {
            unset_dont_use $dc
        }
    }
}

proc sky130_export_pin_tcl {out_tcl} {
    set block [ord::get_db_block]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set fp [open $out_tcl "w"]
    puts $fp "# Fixed deterministic SKY130HD I/O pin placement shared across Stock and OpenFusion legs"
    foreach bt [$block getBTerms] {
        set name [$bt getName]
        set bpins [$bt getBPins]
        if {[llength $bpins] == 0} continue
        set boxes [[lindex $bpins 0] getBoxes]
        if {[llength $boxes] == 0} continue
        set box [lindex $boxes 0]
        set layer [[$box getTechLayer] getName]
        set cx [expr {0.5 * ([$box xMin] + [$box xMax]) / $dbu}]
        set cy [expr {0.5 * ([$box yMin] + [$box yMax]) / $dbu}]
        set w  [expr {double([$box xMax] - [$box xMin]) / $dbu}]
        set h  [expr {double([$box yMax] - [$box yMin]) / $dbu}]
        puts $fp [format "place_pin -pin_name {%s} -layer %s -location {%.3f %.3f} -pin_size {%.3f %.3f} -force_to_die_boundary" \
            $name $layer $cx $cy $w $h]
    }
    close $fp
}

set t_stage [clock seconds]

# -----------------------------------------------------------------------------
# 1. Read SKY130HD Tech/Cell LEF + TT 1.80V 25C (max/setup) & FF 1.95V -40C (min/hold)
#    Multi-corner PnR: setup closure at TT 1.80V 25C, hold closure at FF 1.95V -40C!
# -----------------------------------------------------------------------------
define_corners tt ff
read_liberty -corner tt "$PDK_DIR/sky130_fd_sc_hd__tt_025C_1v80.lib"
read_liberty -corner ff "$PDK_DIR/sky130_fd_sc_hd__ff_n40C_1v95.lib"
read_lef "$PDK_DIR/sky130hd.tlef"
read_lef "$PDK_DIR/sky130_fd_sc_hd_merged.lef"

read_verilog $NETLIST_V
link_design $TOP
sky130_apply_dont_use $is_of
read_sdc $SDC_FILE

source "$PDK_DIR/sky130hd.rc"
set_wire_rc -signal -layer met2
set_wire_rc -clock  -layer met5

# OpenFusion: slight 1.15x coupled-wire cap guard on TT setup corner during opt
if {$is_of} {
    set cap_mult 1.15
    set_layer_rc -corner tt -layer met1 -capacitance [expr {1.72375e-4 * $cap_mult}] -resistance 8.929e-4
    set_layer_rc -corner tt -layer met2 -capacitance [expr {1.36233e-4 * $cap_mult}] -resistance 8.929e-4
    set_layer_rc -corner tt -layer met3 -capacitance [expr {2.14962e-4 * $cap_mult}] -resistance 1.567e-4
    set_layer_rc -corner tt -layer met4 -capacitance [expr {1.48128e-4 * $cap_mult}] -resistance 1.567e-4
    set_layer_rc -corner tt -layer met5 -capacitance [expr {1.54087e-4 * $cap_mult}] -resistance 1.781e-5
}

# -----------------------------------------------------------------------------
# 2. Floorplan, Tracks, I/O Pins, Tapcells, PDN
# -----------------------------------------------------------------------------
set cx0 $CORE_M
set cy0 [expr {round($CORE_M / 2.72) * 2.72}]
set cx1 [expr {$DIE_W - $CORE_M}]
set cy1 [expr {$DIE_H - $cy0}]

initialize_floorplan \
    -die_area  [list 0 0 $DIE_W $DIE_H] \
    -core_area [list $cx0 $cy0 $cx1 $cy1] \
    -site unithd

source "$PDK_DIR/sky130hd.tracks"

if {$PIN_TCL ne "" && [file exists $PIN_TCL]} {
    puts "Loading shared fixed pin placement: $PIN_TCL"
    source $PIN_TCL
} else {
    place_pins -hor_layers met3 -ver_layers met2
    if {$WRITE_PINS ne ""} {
        sky130_export_pin_tcl $WRITE_PINS
        puts "Exported shared pin placement to: $WRITE_PINS"
    }
}

tapcell -distance 14 -tapcell_master sky130_fd_sc_hd__tapvpwrvgnd_1
source "$PDK_DIR/sky130hd.pdn.tcl"
pdngen
set t_stage [log_stage "init_fp_pg" $t_stage]

# -----------------------------------------------------------------------------
# 3. Placement & Pre-CTS Optimization
# -----------------------------------------------------------------------------
set_routing_layers -signal met1-met5 -clock met3-met5
set_global_routing_layer_adjustment met1 0.50
set_global_routing_layer_adjustment met2 0.35
set_global_routing_layer_adjustment met3 0.35
set_global_routing_layer_adjustment met4 0.35
set_global_routing_layer_adjustment met5 0.35

set_placement_padding -global -left 2 -right 2
global_placement -density $GP_DENS -pad_left 2 -pad_right 2 -timing_driven -routability_driven
set_placement_padding -global -left 1 -right 1

repair_tie_fanout -separation 5 sky130_fd_sc_hd__conb_1/HI
repair_tie_fanout -separation 5 sky130_fd_sc_hd__conb_1/LO
detailed_placement -max_displacement {300 300}
estimate_parasitics -placement

sky130_apply_dont_use $is_of
catch {repair_design -max_utilization $MAX_UTIL}
if {$is_of} {
    of_sky130_clean_serial_buffers 90.0
    catch {repair_timing -recover_power 50}
}
detailed_placement -max_displacement {300 300}
write_db post_place.odb
set t_stage [log_stage "place_opt" $t_stage]

# -----------------------------------------------------------------------------
# 4. Clock Tree Synthesis & Post-CTS Optimization
# -----------------------------------------------------------------------------
if {$is_of} {
    set dskip [of_sky130_spatial_icg_opt 64 180.0]
    global_connect
    detailed_placement -max_displacement {300 300}
    estimate_parasitics -placement
    sky130_apply_dont_use 1
    catch {repair_design -max_utilization $MAX_UTIL}
    detailed_placement -max_displacement {300 300}
    if {[llength $dskip] > 0} {
        set_cts_config -skip_nets $dskip
    }
    sky130_unlock_cts_bufs
    clock_tree_synthesis \
        -root_buf sky130_fd_sc_hd__clkbuf_8 \
        -buf_list {sky130_fd_sc_hd__clkbuf_1 sky130_fd_sc_hd__clkbuf_2 sky130_fd_sc_hd__clkbuf_4 sky130_fd_sc_hd__clkbuf_8 sky130_fd_sc_hd__clkbuf_16} \
        -sink_clustering_enable -sink_clustering_size 25 -sink_clustering_max_diameter 80 \
        -apply_ndr none
    repair_clock_nets
    # SKY130HD bottom-up post-CTS clkbuf downsizing
    of_sky130_downsize_clkbufs
    global_connect
    detailed_placement -max_displacement {300 300}

    # Audit OpenFusion C++ CCD buffers: confirm every clkbuf_ccd is on a CLOCK net!
    set block [ord::get_db_block]
    set n_ccd_ok 0; set n_ccd_bad 0
    foreach inst [$block getInsts] {
        set iname [$inst getName]
        if {[string match "*clkbuf_ccd*" $iname]} {
            set it_in [$inst findITerm "A"]
            if {$it_in ne "NULL" && [$it_in getNet] ne "NULL"} {
                set st [[$it_in getNet] getSigType]
                if {$st eq "CLOCK"} { incr n_ccd_ok } else {
                    incr n_ccd_bad
                    puts "WARNING_CCD_NONCLOCK: $iname net=[[$it_in getNet] getName] sigtype=$st"
                }
            }
        }
    }
    puts "OF_SKY130_CCD_AUDIT ok=$n_ccd_ok bad=$n_ccd_bad"

    # Protect clock tree buffers and clock nets during subsequent data RSZ
    set n_dly 0; set n_ckb 0; set n_dt_c 0; set n_dt_n 0
    foreach inst [$block getInsts] {
        set iname [$inst getName]; set mname [[$inst getMaster] getName]
        if {[string match "*delaybuf*" $iname]} { incr n_dly }
        if {[string match "*clkbuf*" $iname] || [string match "*delaybuf*" $iname]} {
            incr n_ckb
            $inst setDoNotTouch true; incr n_dt_c
        } elseif {[regexp {__(dlclkp|sdlclkp)_} $mname]} {
            foreach p {GCLK CLK} {
                set it [$inst findITerm $p]
                if {$it ne "NULL" && [$it getNet] ne "NULL"} {
                    set nn [$it getNet]
                    if {![$nn isDoNotTouch]} { $nn setDoNotTouch true; incr n_dt_n }
                }
            }
        }
    }
    foreach net [$block getNets] {
        set nname [$net getName]
        if {![$net isDoNotTouch] && [regexp {(^clk_i$|^clknet_|^delaynet_|^of_gclk_|/of_gclk_)} $nname]} {
            $net setDoNotTouch true; incr n_dt_n
        }
    }
    puts "CTS_POST_STATS delaybufs=$n_dly clk_bufs=$n_ckb | DONT_TOUCH clkbufs=$n_dt_c nets=$n_dt_n"
} else {
    clock_tree_synthesis \
        -root_buf sky130_fd_sc_hd__clkbuf_8 \
        -buf_list {sky130_fd_sc_hd__clkbuf_2 sky130_fd_sc_hd__clkbuf_4 sky130_fd_sc_hd__clkbuf_8 sky130_fd_sc_hd__clkbuf_16} \
        -sink_clustering_enable -sink_clustering_size 25 -sink_clustering_max_diameter 80 \
        -balance_levels -apply_ndr none
    repair_clock_nets
    global_connect
    detailed_placement -max_displacement {300 300}
    set block [ord::get_db_block]
    set n_dly 0; set n_ckb 0
    foreach inst [$block getInsts] {
        set iname [$inst getName]
        if {[string match "*delaybuf*" $iname]} { incr n_dly }
        if {[string match "*clkbuf*" $iname] || [string match "*delaybuf*" $iname]} { incr n_ckb }
    }
    puts "CTS_POST_STATS delaybufs=$n_dly clk_bufs=$n_ckb"
}

set_propagated_clock [all_clocks]
estimate_parasitics -placement

sky130_apply_dont_use $is_of
if {$is_of} {
    catch {repair_timing -setup -setup_margin 0.35 -max_utilization $MAX_UTIL -phases {LEGACY LAST_GASP} -skip_gate_cloning}
    set n_rm [of_sky130_clean_serial_buffers 90.0]
    if {$n_rm > 0} {
        detailed_placement -max_displacement {300 300}
        estimate_parasitics -placement
        sky130_apply_dont_use 1
        catch {repair_design -max_utilization $MAX_UTIL}
    }
    sky130_unlock_hold_dly
    catch {repair_timing -hold -hold_margin 0.08 -max_utilization $MAX_UTIL -skip_gate_cloning}
    sky130_apply_dont_use 1
    catch {repair_timing -recover_power 50}
} else {
    catch {repair_timing -setup -max_utilization $MAX_UTIL -skip_gate_cloning}
    sky130_unlock_hold_dly
    catch {repair_timing -hold -hold_margin 0.05 -max_utilization $MAX_UTIL -skip_gate_cloning}
    sky130_apply_dont_use 0
}
global_connect
detailed_placement -max_displacement {300 300}
write_db post_cts.odb
set t_stage [log_stage "clock_opt" $t_stage]

# -----------------------------------------------------------------------------
# 5. Global Route, Post-GRT Opt, Filler, Detailed Route
# -----------------------------------------------------------------------------
global_route -congestion_iterations 50 -allow_congestion
estimate_parasitics -global_routing
write_db post_grt.odb

sky130_apply_dont_use $is_of
catch {repair_design -max_utilization [expr {$MAX_UTIL + 2}]}
if {$is_of} {
    catch {repair_timing -setup -setup_margin 0.25 -max_utilization $MAX_UTIL -phases {LEGACY LAST_GASP} -skip_gate_cloning}
    of_sky130_clean_serial_buffers 90.0
    sky130_unlock_hold_dly
    catch {repair_timing -hold -hold_margin 0.08 -max_utilization [expr {$MAX_UTIL + 2}] -skip_gate_cloning}
    sky130_apply_dont_use 1
    catch {repair_timing -recover_power 50}
    catch {repair_design -max_utilization [expr {$MAX_UTIL + 3}]}
} else {
    catch {repair_timing -setup -max_utilization $MAX_UTIL -skip_gate_cloning}
    sky130_unlock_hold_dly
    catch {repair_timing -hold -hold_margin 0.05 -max_utilization [expr {$MAX_UTIL + 2}] -skip_gate_cloning}
    sky130_apply_dont_use 0
    catch {repair_design -max_utilization [expr {$MAX_UTIL + 3}]}
}

global_connect
set_placement_padding -global -left 0 -right 0
if {[catch {detailed_placement -max_displacement {300 300}}]} {
    detailed_placement -max_displacement {600 600}
}
filler_placement sky130_fd_sc_hd__fill_*
global_connect
# Clear any stale routing guides left by prior incremental edits before final global_route -> detailed_route
foreach net [[ord::get_db_block] getNets] {
    if {[llength [$net getGuides]] > 0} {
        $net clearGuides
    }
}
global_route -congestion_iterations 60 -allow_congestion
write_db pre_drt.odb
set t_stage [log_stage "global_route_opt" $t_stage]

detailed_route -output_drc route.drc -droute_end_iter 64 -verbose 1
set n_drvs [detailed_route_num_drvs]
puts "OPENROAD_DRVS=$n_drvs"
set t_stage [log_stage "detailed_route" $t_stage]

# Clean dbModNets & export routed DB + DEF + Verilog
global_connect
set blk [ord::get_db_block]
catch {
    foreach mn [$blk getModNets] {
        odb::dbModNet_destroy $mn
    }
}
estimate_parasitics -global_routing
report_design_area > area.rpt
report_clock_skew -setup -corner tt > final_skew_tt.rpt
report_checks -corner tt -path_delay max -fields {slew capacitance input_pin net} -digits 4 -group_path_count 10 > timing_max_tt.rpt
report_checks -corner ff -path_delay min -fields {slew capacitance input_pin net} -digits 4 -group_path_count 10 > timing_min_ff.rpt
write_def routed.def
write_verilog routed.v
write_db routed.odb
set t_stage [log_stage "export" $t_stage]
puts "OPENROAD_SKY130_DONE mode=$MODE drvs=$n_drvs"
exit
