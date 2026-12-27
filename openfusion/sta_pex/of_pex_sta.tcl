# =============================================================================
# of_pex_sta.tcl — 100% Pure-OSS OpenRCX 2.5D Coupled PEX + Multi-Corner
#                  OpenSTA (Base + Timing-Window Miller SI)
#
#   Mode A — Standalone (ANY PDK / ANY Routed .odb):
#     OF_PEX_STA_STANDALONE=1 \
#     ODB_FILE=<routed.odb> SDC_FILE=<design.sdc> LIB_FILE=<corner.lib> \
#     RCX_RULES=<pdk.rcx_rules> [SPEF_FILE=<existing.spef>] \
#     OUT_DIR=<dir> [CORNER=tt] [DELAY_TYPE=max|min] \
#     [ALPHA_SETUP=0.85] [ALPHA_HOLD=0.70] \
#     openroad -no_init -exit openfusion/sta_pex/of_pex_sta.tcl
#
#   Mode B — SKY130HD Benchmark Harness:
#     BENCH_ROOT=<benchmarks/sky130hd> ODB_FILE=<routed.odb> SDC_FILE=<const.sdc> \
#     OUT_DIR=<dir> CORNER=<tt|ss|ff|rcx_only> \
#     [SPEF_FILE=<existing.spef>] [ALPHA_SETUP=0.85] [ALPHA_HOLD=0.70] \
#     openroad -no_init -exit openfusion/sta_pex/of_pex_sta.tcl
# =============================================================================
set SCRIPT_DIR [file dirname [file normalize [info script]]]
set MILLER_PY  [file join $SCRIPT_DIR of_si_miller.py]
set PYTHON_BIN "python3"
if {[info exists env(PYTHON_BIN)] && $env(PYTHON_BIN) ne ""} {
    set PYTHON_BIN $env(PYTHON_BIN)
}

set standalone 0
if {[info exists env(OF_PEX_STA_STANDALONE)] && $env(OF_PEX_STA_STANDALONE) ne "" && $env(OF_PEX_STA_STANDALONE) ne "0"} {
    set standalone 1
} elseif {![info exists env(BENCH_ROOT)] && [info exists env(LIB_FILE)]} {
    set standalone 1
}

proc of_dump_net_windows {out_tsv} {
    set fp [open $out_tsv "w"]
    puts $fp "# net_name\tearly_ns\tlate_ns\tslew_ns\tis_clk\tslack_ns"
    set block [ord::get_db_block]
    set n_dumped 0
    foreach dbnet [$block getNets] {
        set st [$dbnet getSigType]
        if {$st eq "POWER" || $st eq "GROUND"} continue
        set is_clk [expr {$st eq "CLOCK" ? 1 : 0}]
        set drv_it [$dbnet getFirstOutput]
        set sta_pin ""
        if {$drv_it ne "NULL"} {
            set pname "[[$drv_it getInst] getName]/[[$drv_it getMTerm] getName]"
            set sta_pin [get_pins -quiet $pname]
        } else {
            set bts [$dbnet getBTerms]
            if {[llength $bts] > 0} {
                set sta_pin [get_ports -quiet [[lindex $bts 0] getName]]
            }
        }
        if {[llength $sta_pin] == 0} continue
        set pin [lindex $sta_pin 0]
        if {[catch {
            set ar_min [get_property $pin arrival_min_rise]
            set af_min [get_property $pin arrival_min_fall]
            set ar_max [get_property $pin arrival_max_rise]
            set af_max [get_property $pin arrival_max_fall]
            set sr [get_property $pin slew_max_rise]
            set sf [get_property $pin slew_max_fall]
            set slk [get_property $pin slack_max]
        }]} continue
        set early [expr {min($ar_min, $af_min)}]
        set late  [expr {max($ar_max, $af_max)}]
        set slew  [expr {max($sr, $sf)}]
        if {$slew > 1e5 || $slew < 0.0} { set slew 0.15 }
        if {$slk > 1e5 || $slk < -1e5} { set slk 999.0 }
        set nname [string map {\\[ [ \\] ]} [$dbnet getName]]
        puts $fp [format "%s\t%.4f\t%.4f\t%.4f\t%d\t%.4f" $nname $early $late $slew $is_clk $slk]
        incr n_dumped
    }
    close $fp
    return $n_dumped
}

proc of_eval_r2r_metrics {delay_type} {
    set paths [find_timing_paths -path_delay $delay_type \
        -from [all_registers -clock_pins] -to [all_registers -data_pins] \
        -group_path_count 2000 -slack_max 0.5]
    if {[llength $paths] == 0} {
        set paths [find_timing_paths -path_delay $delay_type \
            -from [all_registers -clock_pins] -to [all_registers -data_pins] \
            -group_path_count 1]
    }
    set wns 1e9
    set tns 0.0
    set nve 0
    set worst_ep "NONE"
    foreach pe $paths {
        set s [get_property $pe slack]
        if {$s < $wns} {
            set wns $s
            set worst_ep [get_full_name [get_property $pe endpoint]]
        }
        if {$s < 0.0} {
            set tns [expr {$tns + $s}]
            incr nve
        }
    }
    if {$wns > 1e8} { set wns 0.0 }
    return [list $wns $tns $nve $worst_ep]
}

proc of_compute_wl_and_area {} {
    set block [ord::get_db_block]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set core [$block getCoreArea]
    set core_area [expr {double([$core xMax] - [$core xMin]) * double([$core yMax] - [$core yMin]) / ($dbu * $dbu)}]
    set die [$block getDieArea]
    set die_area [expr {double([$die xMax] - [$die xMin]) * double([$die yMax] - [$die yMin]) / ($dbu * $dbu)}]

    set std_area 0.0
    set n_std 0
    set n_ff 0
    set n_icg 0
    set n_clkbuf 0
    foreach inst [$block getInsts] {
        set m [$inst getMaster]
        set mt [$m getType]
        set mn [$m getName]
        if {[string match "CORE_SPACER*" $mt] || [string match "ENDCAP*" $mt] \
            || [regexp -nocase {(__fill_|__decap_|__tapvpwrvgnd_|^FILL|^TAP)} $mn]} continue
        incr n_std
        set bb [$inst getBBox]
        set std_area [expr {$std_area + double([$bb xMax] - [$bb xMin]) * double([$bb yMax] - [$bb yMin]) / ($dbu * $dbu)}]
        if {[regexp -nocase {(__df|__edf|__sdf|__sedf|DFF)} $mn]} { incr n_ff }
        if {[regexp -nocase {(dlclkp|sdlclkp|clkg|icg)} $mn]} { incr n_icg }
        set iname [$inst getName]
        if {[string match "*clkbuf*" $iname] || [string match "*delaybuf*" $iname]} { incr n_clkbuf }
    }

    # Compute exact routed WL from routed.def if present alongside ODB_FILE
    set wl_um 0.0
    set def_path "[file dirname $::odb_file]/routed.def"
    if {[file exists $def_path]} {
        if {![catch {set wl_out [exec $::PYTHON_BIN -c {
import re, sys
wl = 0.0
dbu = 1000.0
in_nets = False
with open(sys.argv[1], errors='replace') as f:
    for line in f:
        s = line.strip()
        if s.startswith('UNITS DISTANCE MICRONS'):
            dbu = float(s.split()[3])
        elif s.startswith('NETS '):
            in_nets = True
        elif in_nets and s.startswith('END NETS'):
            break
        elif in_nets and ('(' in s):
            pts = re.findall(r'\(\s*([0-9*-]+)\s+([0-9*-]+)', s)
            px = py = None
            for xs, ys in pts:
                x = px if xs == '*' else int(xs)
                y = py if ys == '*' else int(ys)
                if px is not None and py is not None:
                    wl += abs(x - px) + abs(y - py)
                px, py = x, y
print(f"{wl/dbu:.1f}")
} $def_path]}]} {
            set wl_um $wl_out
        }
    }
    set util [expr {$core_area > 0 ? 100.0 * $std_area / $core_area : 0.0}]
    puts [format "OF_PHYS_SUMMARY std_cells=%d ff=%d icg=%d clkbuf=%d std_area_um2=%.1f core_area_um2=%.1f die_area_um2=%.1f util_pct=%.2f routed_wl_um=%.1f" \
        $n_std $n_ff $n_icg $n_clkbuf $std_area $core_area $die_area $util $wl_um]
}

set odb_file  $env(ODB_FILE)
set out_dir   $env(OUT_DIR)
set corner    "tt"
if {[info exists env(CORNER)] && $env(CORNER) ne ""} { set corner $env(CORNER) }
set a_s 0.85; if {[info exists env(ALPHA_SETUP)] && $env(ALPHA_SETUP) ne ""} { set a_s $env(ALPHA_SETUP) }
set a_h 0.70; if {[info exists env(ALPHA_HOLD)] && $env(ALPHA_HOLD) ne ""}  { set a_h $env(ALPHA_HOLD) }
file mkdir $out_dir

if {$standalone} {
    if {![info exists env(LIB_FILE)] || $env(LIB_FILE) eq ""} {
        error "OF_PEX_STA_STANDALONE=1 requires LIB_FILE=/path/to/corner.lib"
    }
    set lib_file  $env(LIB_FILE)
    set rcx_rules ""; if {[info exists env(RCX_RULES)]} { set rcx_rules $env(RCX_RULES) }
    set spef_raw  "$out_dir/openrcx_${corner}.spef"
    if {[info exists env(SPEF_FILE)] && $env(SPEF_FILE) ne ""} {
        set spef_raw $env(SPEF_FILE)
    }
    if {$corner ne "rcx_only" && (![info exists env(SDC_FILE)] || $env(SDC_FILE) eq "")} {
        error "OF_PEX_STA_STANDALONE=1 requires SDC_FILE=/path/to/design.sdc"
    }
    set sdc_file ""; if {[info exists env(SDC_FILE)]} { set sdc_file $env(SDC_FILE) }
} else {
    set BENCH_ROOT $env(BENCH_ROOT)
    set PDK_DIR    "$BENCH_ROOT/pdk/sky130hd"
    set sdc_file   $env(SDC_FILE)
    set rcx_rules  "$PDK_DIR/sky130hd.rcx_rules"
    set spef_raw   "$out_dir/openrcx_sky130hd.spef"
    if {[info exists env(SPEF_FILE)] && $env(SPEF_FILE) ne ""} {
        set spef_raw $env(SPEF_FILE)
    }
    array set lib_map {
        tt sky130_fd_sc_hd__tt_025C_1v80.lib
        ss sky130_fd_sc_hd__ss_n40C_1v40.lib
        ff sky130_fd_sc_hd__ff_n40C_1v95.lib
    }
    if {$corner eq "rcx_only"} {
        set lib_file "$PDK_DIR/$lib_map(tt)"
    } else {
        set lib_file "$PDK_DIR/$lib_map($corner)"
    }
}

if {$corner eq "rcx_only"} {
    read_liberty $lib_file
    read_db $odb_file
    set t0 [clock milliseconds]
    define_process_corner -ext_model_index 0 X
    extract_parasitics -ext_model_file $rcx_rules \
        -cc_model 12 -max_res 0 -context_depth 10 -coupling_threshold 0.1
    write_spef $spef_raw
    set dt_rcx [expr {([clock milliseconds] - $t0) / 1000.0}]
    of_compute_wl_and_area
    puts [format "OF_OPENRCX_DONE time=%.2fs spef=%s" $dt_rcx $spef_raw]
    exit
}

read_liberty $lib_file
read_db $odb_file
read_sdc $sdc_file
set_propagated_clock [all_clocks]

# Extract OpenRCX SPEF if not already provided
set dt_rcx 0.0
if {![file exists $spef_raw]} {
    if {$rcx_rules eq "" || ![file exists $rcx_rules]} {
        error "Neither existing SPEF_FILE nor valid RCX_RULES provided for parasitic extraction"
    }
    set t0 [clock milliseconds]
    define_process_corner -ext_model_index 0 X
    extract_parasitics -ext_model_file $rcx_rules \
        -cc_model 12 -max_res 0 -context_depth 10 -coupling_threshold 0.1
    write_spef $spef_raw
    set dt_rcx [expr {([clock milliseconds] - $t0) / 1000.0}]
}

if {$corner eq "tt" || $standalone} {
    of_compute_wl_and_area
}

set win_tsv   "$out_dir/windows_${corner}.tsv"
set spef_si_s "$out_dir/openrcx_${corner}_si_setup.spef"
set spef_si_h "$out_dir/openrcx_${corner}_si_hold.spef"
set vic_rpt   "$out_dir/si_victims_${corner}.rpt"

if {[info exists env(DELAY_TYPE)] && $env(DELAY_TYPE) ne ""} {
    set dtype $env(DELAY_TYPE)
} else {
    set dtype [expr {($corner eq "ff" || $corner eq "bc") ? "min" : "max"}]
}

# Step 1: Pass-1 Base OpenSTA (Coupled SPEF loaded, coupling grounded at 1.0x)
set t1 [clock milliseconds]
read_spef $spef_raw
set wns_full_base [worst_slack -$dtype]
set tns_full_base [total_negative_slack -$dtype]
lassign [of_eval_r2r_metrics $dtype] wns_base tns_base nve_base ep_base
set n_win [of_dump_net_windows $win_tsv]
if {$corner eq "tt" || $standalone} {
    report_power > "$out_dir/of_sta_${corner}_base_power.rpt"
    report_clock_skew -[expr {$dtype eq "min" ? "hold" : "setup"}] > "$out_dir/of_sta_${corner}_base_skew.rpt"
}
report_checks -path_delay $dtype -fields {slew capacitance input_pin net} -digits 4 -group_path_count 5 > "$out_dir/of_sta_${corner}_base_paths.rpt"
set dt_sta1 [expr {([clock milliseconds] - $t1) / 1000.0}]

# Step 2: OpenFusion Timing-Window-Aware Miller SI Effective SPEF
set t2 [clock milliseconds]
if {$dtype eq "min"} {
    set py_out [exec $PYTHON_BIN $MILLER_PY \
        --in-spef $spef_raw --win-tsv $win_tsv \
        --out-hold $spef_si_h --out-report $vic_rpt \
        --alpha-setup $a_s --alpha-hold $a_h]
    set spef_si_use $spef_si_h
} else {
    set py_out [exec $PYTHON_BIN $MILLER_PY \
        --in-spef $spef_raw --win-tsv $win_tsv \
        --out-setup $spef_si_s --out-report $vic_rpt \
        --alpha-setup $a_s --alpha-hold $a_h]
    set spef_si_use $spef_si_s
}
puts $py_out
set dt_si [expr {([clock milliseconds] - $t2) / 1000.0}]

# Step 3: Pass-2 SI-Aware OpenSTA on Effective Miller SPEF
set t3 [clock milliseconds]
read_spef $spef_si_use
lassign [of_eval_r2r_metrics $dtype] wns_si tns_si nve_si ep_si
set wns_full_si [worst_slack -$dtype]
set tns_full_si [total_negative_slack -$dtype]
set dt_sta2 [expr {([clock milliseconds] - $t3) / 1000.0}]

report_checks -path_delay $dtype -fields {slew capacitance input_pin net} -digits 4 -group_path_count 10 > "$out_dir/of_sta_${corner}_si_paths.rpt"
report_clock_skew -[expr {$dtype eq "min" ? "hold" : "setup"}] > "$out_dir/of_sta_${corner}_si_skew.rpt"
if {$corner eq "tt" || $standalone} {
    report_power > "$out_dir/of_sta_${corner}_si_power.rpt"
}

puts [format "OF_PEX_STA(%s/%s): RCX=%.2fs STA1=%.2fs SI=%.2fs STA2=%.2fs (wins=%d) | Base_R2R=%+.4f ns (TNS=%.2f NVE=%d) -> SI_R2R=%+.4f ns (TNS=%.2f NVE=%d, dSI=%+.4f ns) | Base_Full=%+.4f ns (TNS=%.2f) -> SI_Full=%+.4f ns (TNS=%.2f) | Worst=%s" \
    $corner $dtype $dt_rcx $dt_sta1 $dt_si $dt_sta2 $n_win \
    $wns_base $tns_base $nve_base $wns_si $tns_si $nve_si [expr {$wns_si - $wns_base}] \
    $wns_full_base $tns_full_base $wns_full_si $tns_full_si $ep_si]
exit
