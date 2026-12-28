# =============================================================================
# of_postroute_eco.tcl — OpenFusion PDK-Agnostic Pure-OSS Closed-Loop
#                        Post-Route ECO Driven by OpenRCX + Miller-SI OpenSTA
#
#   Zero proprietary dependencies! Works on SKY130HD, ASAP7, Nangate45, or any
#   standard-cell PDK via environment configuration:
#     IN_ODB          : input routed.odb (read-only)
#     SDC_FILE        : design .sdc
#     OUT_DIR         : output directory
#     LIB_WC          : slow/setup corner Liberty (.lib)
#     LIB_BC          : fast/hold  corner Liberty (.lib)
#     SPEF_WC_SI      : OpenRCX + Miller-SI WC setup SPEF (from of_pex_sta.tcl)
#     SPEF_BC_SI      : OpenRCX + Miller-SI BC hold  SPEF (from of_pex_sta.tcl)
#   Optional PDK / tuning env vars:
#     SIG_LAYERS      : signal routing layer range (default "met1-met5")
#     CLK_LAYERS      : clock  routing layer range (default "met3-met5")
#     DONT_USE_LIST   : space-separated dont_use patterns
#     ECO_MODE        : "balanced" (default), "speed", or "power"
#     ECO_FOCUS_R2R   : 1 (default) masks primary I/O during setup ECO
#     ECO_SETUP_MARGIN: setup margin in ns (default 0.06)
#     ECO_HOLD_MARGIN : hold  margin in ns (default 0.03)
#     ECO_PWR_FIRST   : 1 runs safe downsizing before upsizing (high-util mode)
#     ECO_MAX_PASSES  : max repair_timing passes (default 4)
#     ECO_TNS_PCT     : repair_tns end percent (default 100)
#     ECO_RSZ_SEQ     : optional move sequence (e.g. "swap" for zero-displacement)
#     ECO_INCR_ROUTE  : 1 uses surgical net-halo incremental FlexDR (requires patched OpenROAD; default 0)
#     ECO_HALO_UM     : spatial halo around changed instances in um when ECO_INCR_ROUTE=1 (default 2.5)
#     ECO_CONDENSE_BUFS: 1 enables T2.2 directional-NLDM batched buffer condensation (default 0)
#     ECO_CRIT_SIZER_SPEF: 1 enables live-SPEF critical-path sizer (OF_RSZ_CRIT_SIZER_SPEF=1; default 0)
#     ECO_PIN_SWAP    : 1 enables exact FuncExpr critical pin swapping (OF_RSZ_PIN_SWAP=1; default 0)
#     ECO_CRIT_DEBUF  : 1 enables critical-path redundant buffer removal (OF_RSZ_CRIT_DEBUFFER=1; default 0)
#     ECO_CLONE_DRIVERS: 1 enables 2-way spatial cloning of high-fanout critical drivers (default 0)
#     ECO_POSTROUTE_CCD: 1 runs post-route live-SPEF useful-skew CCD via of_run_postroute_ccd (default 0)
#     ECO_MULTITIER_NDR: 1 applies PDK-agnostic 4-tier 1W spacing NDR via of_multitier_ndr.tcl (default 0)
#     ECO_ELEVATE_TOP_N: elevate Top-N Miller-SI victims onto upper metal layers with 2S spacing (default 0)
#     SI_VICTIMS_WC   : optional path to si_victims_wc.rpt from of_si_miller.py
#     UPPER_LAYERS    : upper metal layers for 2S NDR elevation (e.g. "met4 met5" or "M4 M5 M6 M7")
#     UPPER_NDR_MIN_LAYER: integer routing layer index for OF_GRT_ELEVATE_MIN_LAYER (default 4)
#     DRT_ITERS       : detailed_route iterations (default 48)
#     THREADS         : thread count (default 8)
# =============================================================================
set threads 8; if {[info exists env(THREADS)]} { set threads $env(THREADS) }
set_thread_count $threads

set in_odb     $env(IN_ODB)
set sdc_file   $env(SDC_FILE)
set out_dir    $env(OUT_DIR)
set lib_wc     $env(LIB_WC)
set lib_bc     $env(LIB_BC)
set spef_wc_si $env(SPEF_WC_SI)
set spef_bc_si $env(SPEF_BC_SI)

set sig_layers "met1-met5"; if {[info exists env(SIG_LAYERS)]}       { set sig_layers $env(SIG_LAYERS) }
set clk_layers "met3-met5"; if {[info exists env(CLK_LAYERS)]}       { set clk_layers $env(CLK_LAYERS) }
set dont_use_l "";          if {[info exists env(DONT_USE_LIST)]}    { set dont_use_l $env(DONT_USE_LIST) }
set eco_mode   "balanced";  if {[info exists env(ECO_MODE)]}         { set eco_mode   $env(ECO_MODE) }
set smargin    0.06;        if {[info exists env(ECO_SETUP_MARGIN)]} { set smargin    $env(ECO_SETUP_MARGIN) }
set hmargin    0.030;       if {[info exists env(ECO_HOLD_MARGIN)]}  { set hmargin    $env(ECO_HOLD_MARGIN) }
set pwr_en     1;           if {[info exists env(ECO_PWR_ENABLE)]}   { set pwr_en     $env(ECO_PWR_ENABLE) }
set pwr_min_sl 0.50;        if {[info exists env(ECO_PWR_MIN_SLK)]}  { set pwr_min_sl $env(ECO_PWR_MIN_SLK) }
set pwr_max_sw 0.18;        if {[info exists env(ECO_PWR_MAX_SLEW)]} { set pwr_max_sw $env(ECO_PWR_MAX_SLEW) }
set drt_iters  48;          if {[info exists env(DRT_ITERS)]}        { set drt_iters  $env(DRT_ITERS) }
set focus_r2r  1;           if {[info exists env(ECO_FOCUS_R2R)]}    { set focus_r2r  $env(ECO_FOCUS_R2R) }
set pwr_first  0;           if {[info exists env(ECO_PWR_FIRST)]}    { set pwr_first  $env(ECO_PWR_FIRST) }
set max_passes 4;           if {[info exists env(ECO_MAX_PASSES)]}   { set max_passes $env(ECO_MAX_PASSES) }
set tns_pct    100;         if {[info exists env(ECO_TNS_PCT)]}      { set tns_pct    $env(ECO_TNS_PCT) }
set rsz_seq    "";          if {[info exists env(ECO_RSZ_SEQ)]}      { set rsz_seq    $env(ECO_RSZ_SEQ) }
set max_util   84;          if {[info exists env(ECO_MAX_UTIL)]}     { set max_util   $env(ECO_MAX_UTIL) }
set incr_rt    0;           if {[info exists env(ECO_INCR_ROUTE)]}      { set incr_rt    $env(ECO_INCR_ROUTE) }
set halo_um    2.5;         if {[info exists env(ECO_HALO_UM)]}         { set halo_um    $env(ECO_HALO_UM) }
set do_cond    0;           if {[info exists env(ECO_CONDENSE_BUFS)]}   { set do_cond    $env(ECO_CONDENSE_BUFS) }
set do_csizer  0;           if {[info exists env(ECO_CRIT_SIZER_SPEF)]} { set do_csizer  $env(ECO_CRIT_SIZER_SPEF) }
set do_pswap   0;           if {[info exists env(ECO_PIN_SWAP)]}        { set do_pswap   $env(ECO_PIN_SWAP) }
set do_cdebuf  0;           if {[info exists env(ECO_CRIT_DEBUF)]}      { set do_cdebuf  $env(ECO_CRIT_DEBUF) }
set do_clone   0;           if {[info exists env(ECO_CLONE_DRIVERS)]}   { set do_clone   $env(ECO_CLONE_DRIVERS) }
set do_pr_ccd  0;           if {[info exists env(ECO_POSTROUTE_CCD)]}   { set do_pr_ccd  $env(ECO_POSTROUTE_CCD) }
set do_mt_ndr  0;           if {[info exists env(ECO_MULTITIER_NDR)]}   { set do_mt_ndr  $env(ECO_MULTITIER_NDR) }
set elev_n     0;           if {[info exists env(ECO_ELEVATE_TOP_N)]}   { set elev_n     $env(ECO_ELEVATE_TOP_N) }
set script_dir [file dirname [file normalize [info script]]]
set si_rpt_wc  "";          if {[info exists env(SI_VICTIMS_WC)]}       { set si_rpt_wc  $env(SI_VICTIMS_WC) }
set upper_lyrs "";          if {[info exists env(UPPER_LAYERS)]}        { set upper_lyrs $env(UPPER_LAYERS) }
set elev_min_l 4;           if {[info exists env(UPPER_NDR_MIN_LAYER)]} { set elev_min_l $env(UPPER_NDR_MIN_LAYER) }

file mkdir $out_dir
cd $out_dir

proc of_eco_r2r_stat {tag} {
    set p [find_timing_paths -path_delay max \
        -from [all_registers -clock_pins] -to [all_registers -data_pins] \
        -group_path_count 2000 -slack_max 0.0]
    set w 1e9; set t 0.0
    foreach pe $p {
        set s [get_property $pe slack]
        if {$s < $w} { set w $s }
        set t [expr {$t + $s}]
    }
    if {[llength $p] == 0} {
        set p1 [find_timing_paths -path_delay max \
            -from [all_registers -clock_pins] -to [all_registers -data_pins] \
            -group_path_count 1]
        set w [expr {[llength $p1] > 0 ? [get_property [lindex $p1 0] slack] : 0.0}]
    }
    set h [find_timing_paths -path_delay min \
        -from [all_registers -clock_pins] -to [all_registers -data_pins] \
        -group_path_count 50 -slack_max 0.05]
    set hw 1e9; set hnve 0
    foreach pe $h {
        set s [get_property $pe slack]
        if {$s < $hw} { set hw $s }
        if {$s < 0.0} { incr hnve }
    }
    if {[llength $h] == 0} {
        set h1 [find_timing_paths -path_delay min \
            -from [all_registers -clock_pins] -to [all_registers -data_pins] \
            -group_path_count 1]
        set hw [expr {[llength $h1] > 0 ? [get_property [lindex $h1 0] slack] : 0.0}]
    }
    puts [format "OF_ECO_STAT %-18s | WC_R2R=%+.4f (TNS=%.2f NVE=%d) | Full=%+.4f | BC_R2R=%+.4f (hNVE=%d)" \
        $tag $w $t [llength $p] [worst_slack -max] $hw $hnve]
    flush stdout
    return [list $w $t [llength $p] $hw $hnve]
}

proc of_safe_power_eco {min_slack_ns max_slew_ns} {
    # PDK-agnostic absolute-slack-guarded same-or-smaller-width downsizing using
    # Liberty equivalence classes (zero overlap / zero placement perturbation!).
    set db [ord::get_db]
    set blk [ord::get_db_block]
    set n_down 0
    worst_slack -max

    foreach inst [$blk getInsts] {
        set master [$inst getMaster]
        if {[$master getType] ne "CORE"} continue
        set sinst [get_cells -quiet [$inst getName]]
        if {[llength $sinst] == 0} continue
        set lc [get_lib_cells -of_objects [lindex $sinst 0]]
        if {[llength $lc] == 0} continue
        set lc0 [lindex $lc 0]
        if {[get_property $lc0 is_sequential] || [get_property $lc0 is_clock_gate]} continue

        set out_it "NULL"; set out_cnt 0
        foreach it [$inst getITerms] {
            if {[$it getSigType] eq "POWER" || [$it getSigType] eq "GROUND"} continue
            if {[$it getIoType] eq "OUTPUT"} { set out_it $it; incr out_cnt }
        }
        if {$out_cnt != 1 || $out_it eq "NULL"} continue
        set net [$out_it getNet]
        if {$net eq "NULL" || [$net getSigType] eq "CLOCK"} continue
        set fo [expr {[llength [$net getITerms]] - 1 + [llength [$net getBTerms]]}]
        if {$fo > 3} continue

        set pname "[$inst getName]/[[$out_it getMTerm] getName]"
        set sp [get_pins -quiet $pname]
        if {[llength $sp] == 0} continue
        set pin [lindex $sp 0]
        if {[catch {
            set slk [get_property $pin slack_max]
            set sr  [get_property $pin slew_max_rise]
            set sf  [get_property $pin slew_max_fall]
        }]} continue
        set slew [expr {max($sr, $sf)}]
        if {$slk < $min_slack_ns || $slk > 1e5} continue
        if {$slew > $max_slew_ns || $slew < 0.0} continue

        # Pick next strictly smaller-area equivalent cell (width <= current width)
        set cur_w [$master getWidth]
        set cur_a [get_property $lc0 area]
        set best_m ""; set best_a $cur_a
        if {![catch {set eqs [sta::equiv_cells $lc0]}]} {
            foreach c $eqs {
                set cm [$db findMaster [get_name $c]]
                if {$cm eq "NULL" || [$cm getType] ne "CORE"} continue
                if {[$cm getWidth] > $cur_w} continue
                set ca [get_property $c area]
                if {$ca < $best_a - 1e-4 && $ca >= $cur_a * 0.45} {
                    set best_a $ca
                    set best_m $cm
                }
            }
        }
        if {$best_m ne "" && $best_m ne $master} {
            if {![catch {$inst swapMaster $best_m}]} { incr n_down }
        }
    }
    puts "OF_SAFE_PWR_ECO: downsized=$n_down (min_slk=${min_slack_ns}ns max_slew=${max_slew_ns}ns)"
    flush stdout
    return $n_down
}

proc of_eco_legalize {} {
    if {![catch {detailed_placement -max_displacement {20 4}}]} { return }
    if {![catch {detailed_placement -max_displacement {40 10}}]} { return }
    puts "OF_ECO_DPL_RETRY: {40 10} tight, retrying {150 60}..."
    if {![catch {detailed_placement -max_displacement {150 60}}]} { return }
    detailed_placement -max_displacement {300 300}
}

proc of_strip_signal_wires {} {
    set blk [ord::get_db_block]
    set n_stripped 0
    foreach net [$blk getNets] {
        set st [$net getSigType]
        if {$st eq "POWER" || $st eq "GROUND"} continue
        set w [$net getWire]
        if {$w ne "NULL"} { odb::dbWire_destroy $w; incr n_stripped }
    }
    puts "OF_ECO_STRIP_WIRES: stripped $n_stripped wires for clean incremental DRT"
}

proc of_same_pin_geometry {m_old m_new} {
    if {$m_old eq "NULL" || $m_new eq "NULL"} { return 0 }
    if {[$m_old getWidth] != [$m_new getWidth] || [$m_old getHeight] != [$m_new getHeight]} { return 0 }
    foreach mt [$m_old getMTerms] {
        set st [$mt getSigType]
        if {$st eq "POWER" || $st eq "GROUND"} continue
        set mt2 [$m_new findMTerm [$mt getName]]
        if {$mt2 eq "NULL"} { return 0 }
        set g1 {}; set g2 {}
        foreach p [$mt getMPins]  { foreach b [$p getGeometry] { lappend g1 [list [[$b getTechLayer] getName] [$b xMin] [$b yMin] [$b xMax] [$b yMax]] } }
        foreach p [$mt2 getMPins] { foreach b [$p getGeometry] { lappend g2 [list [[$b getTechLayer] getName] [$b xMin] [$b yMin] [$b xMax] [$b yMax]] } }
        if {[lsort $g1] ne [lsort $g2]} { return 0 }
    }
    return 1
}

proc of_elevate_si_victims {si_rpt top_n upper_layers out_file} {
    if {$top_n <= 0 || $upper_layers eq ""} {
        set fp [open $out_file w]; close $fp
        return {}
    }
    set db [ord::get_db]; set tech [$db getTech]; set blk [ord::get_db_block]
    set dbu [expr {double([$blk getDbUnitsPerMicron])}]
    set ndr [$blk findNonDefaultRule "OF_SI_2S_UPPER"]
    if {$ndr eq "NULL"} {
        set ndr [odb::dbTechNonDefaultRule_create $blk "OF_SI_2S_UPPER"]
        foreach lyr [$tech getLayers] {
            if {[$lyr getType] ne "ROUTING"} continue
            set lname [$lyr getName]
            set lr [odb::dbTechLayerRule_create $ndr $lyr]
            $lr setWidth [$lyr getWidth]
            if {[lsearch -exact $upper_layers $lname] >= 0} {
                # 2-track effective spacing on upper layers (zero M1-M3 pin-escape impact!)
                set pitch [$lyr getPitch]
                set sp [expr {$pitch > [$lyr getWidth] ? (2 * $pitch - [$lyr getWidth]) : (2 * [$lyr getSpacing])}]
                $lr setSpacing $sp
            } else {
                $lr setSpacing [$lyr getSpacing]
            }
        }
    }
    set cands {}; array set seen {}
    if {$si_rpt ne "" && [file exists $si_rpt]} {
        set rfp [open $si_rpt r]
        while {[gets $rfp line] >= 0} {
            if {[regexp {^\s*(\d+)\s+([+-]?[0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+[0-9.]+%\s+(\S+)} \
                     $line -> rank slk dc_si c_cc c_tot nname]} {
                if {$slk >= -0.03 || $dc_si < 0.0025 || [info exists seen($nname)]} continue
                set net [$blk findNet $nname]
                if {$net eq "NULL" || [$net getSigType] ne "SIGNAL" || [$net isDoNotTouch]} continue
                set iterms [$net getITerms]
                if {[llength $iterms] < 2 || [llength $iterms] > 40} continue
                set seen($nname) 1
                lappend cands [list [expr {$dc_si * (1.0 + max(0.0, -$slk))}] $nname]
            }
        }
        close $rfp
    }
    set cands [lsort -real -decreasing -index 0 $cands]
    set sel {}; set fp [open $out_file w]
    foreach c $cands {
        if {[llength $sel] >= $top_n} break
        set nname [lindex $c 1]
        set net [$blk findNet $nname]
        if {$net ne "NULL"} {
            $net setNonDefaultRule $ndr
            puts $fp $nname
            lappend sel $nname
        }
    }
    close $fp
    puts "OF_ECO_ELEVATE_SI: assigned OF_SI_2S_UPPER to [llength $sel]/$top_n Miller-SI victims"
    return $sel
}

proc of_portfix_and_clean {} {
    set blk [ord::get_db_block]
    catch { foreach mn [$blk getModNets] { odb::dbModNet_destroy $mn } }
    set pfix_cnt 0
    foreach bt [$blk getBTerms] {
        set bname [$bt getName]; set bnet [$bt getNet]
        set colliding [$blk findNet $bname]
        if {$colliding ne "NULL" && $colliding ne $bnet} {
            $colliding rename "${bname}__int"
            incr pfix_cnt
        }
    }
    puts "PORTFIX_RENAMED_NETS=$pfix_cnt"
}

set t0 [clock seconds]
define_corners wc bc
read_liberty -corner wc $lib_wc
read_liberty -corner bc $lib_bc
read_db $in_odb
if {$dont_use_l ne ""} { set_dont_use $dont_use_l }
read_sdc $sdc_file
set_propagated_clock [all_clocks]

# Snapshot initial instance masters & locations for surgical incremental halo detection
array set pre_inst_sig {}
if {$incr_rt} {
    set _blk0 [ord::get_db_block]
    foreach _i [$_blk0 getInsts] {
        set _nm [$_i getName]
        set _bb [$_i getBBox]
        set pre_inst_sig($_nm) "[[$_i getMaster] getName]|[$_bb xMin]|[$_bb yMin]|[$_bb xMax]|[$_bb yMax]"
    }
}

set_routing_layers -signal $sig_layers -clock $clk_layers
global_route -congestion_iterations 15 -allow_congestion

read_spef -corner wc $spef_wc_si
read_spef -corner bc $spef_bc_si
of_eco_r2r_stat "PRE_ECO_SI"

if {$pwr_first && $pwr_en && $eco_mode ne "speed"} {
    of_safe_power_eco $pwr_min_sl $pwr_max_sw
    read_spef -corner wc $spef_wc_si
    read_spef -corner bc $spef_bc_si
    of_eco_r2r_stat "POST_PWR_FIRST"
}

if {$eco_mode ne "power"} {
    if {$focus_r2r} {
        catch { set_false_path -from [all_inputs -no_clocks] }
        catch { set_false_path -to [all_outputs] }
        of_eco_r2r_stat "MASKED_IO_R2R"
    }
    set rsz_cmd [list repair_timing -setup -setup_margin $smargin -repair_tns $tns_pct -max_utilization $max_util \
        -skip_buffering -skip_gate_cloning -skip_buffer_removal -max_passes $max_passes]
    if {$rsz_seq ne ""} { lappend rsz_cmd -sequence $rsz_seq }
    catch { eval $rsz_cmd } err_s
    if {$err_s ne ""} { puts "OF_ECO_WARN_SETUP: $err_s" }
    of_eco_r2r_stat "POST_SETUP_ECO"

    if {$focus_r2r} {
        read_sdc $sdc_file
        set_propagated_clock [all_clocks]
    }
    of_eco_legalize
    global_route -congestion_iterations 20 -allow_congestion
    read_spef -corner wc $spef_wc_si
    read_spef -corner bc $spef_bc_si
    of_eco_r2r_stat "POST_SETUP_DPL"

    # Optional OpenFusion v1.2 live-SPEF critical sizer / pin-swap / debuffer / spatial cloner
    if {$do_clone && [file exists [file join $script_dir "of_crit_clone.tcl"]]} {
        source [file join $script_dir "of_crit_clone.tcl"]
        of_clone_crit_drivers -slack_thresh 0.05 -min_fanout 8 -max_trials 30 -rc_mode -global_routing
        of_eco_legalize
        read_spef -corner wc $spef_wc_si
        read_spef -corner bc $spef_bc_si
        of_eco_r2r_stat "POST_CRIT_CLONE"
    }
    if {$do_csizer || $do_pswap || $do_cdebuf} {
        set env(OF_RSZ_CONE_POWER_RECOVERY) 1
        set env(OF_RSZ_SKIP_STOCK_RECOVER) 1
        set env(OF_RSZ_SKIP_UNBUF) 1
        set env(OF_RSZ_PRESERVE_SPEF) 1
        set env(OF_RSZ_CRIT_SIZER_SPEF) $do_csizer
        set env(OF_RSZ_PIN_SWAP) $do_pswap
        set env(OF_RSZ_CRIT_DEBUFFER) $do_cdebuf
        catch { repair_timing -recover_power 50 } err_cs
        if {$err_cs ne ""} { puts "OF_ECO_WARN_CRIT_SPEF: $err_cs" }
        set env(OF_RSZ_CRIT_SIZER_SPEF) 0
        set env(OF_RSZ_PIN_SWAP) 0
        set env(OF_RSZ_CRIT_DEBUFFER) 0
        set env(OF_RSZ_SKIP_STOCK_RECOVER) 0
        set env(OF_RSZ_SKIP_UNBUF) 0
        set env(OF_RSZ_PRESERVE_SPEF) 0
        of_eco_legalize
        read_spef -corner wc $spef_wc_si
        read_spef -corner bc $spef_bc_si
        of_eco_r2r_stat "POST_CRIT_SPEF"
    }
    if {$do_pr_ccd && [llength [info commands of_run_postroute_ccd]] > 0} {
        set env(OF_CTS_USEFUL_SKEW) 1
        set env(OF_CTS_CCD_EXACT_GRAPH) 1
        set env(OF_CTS_CCD_PRESERVE_SPEF) 1
        catch { of_run_postroute_ccd } err_ccd
        if {$err_ccd ne ""} { puts "OF_ECO_WARN_CCD: $err_ccd" }
        of_eco_legalize
        read_spef -corner wc $spef_wc_si
        read_spef -corner bc $spef_bc_si
        of_eco_r2r_stat "POST_ROUTE_CCD"
    }
}

if {$do_cond && $eco_mode ne "speed"} {
    estimate_parasitics -placement
    read_spef -corner wc $spef_wc_si
    read_spef -corner bc $spef_bc_si
    set env(OF_RSZ_CONE_POWER_RECOVERY) 1
    set env(OF_RSZ_CONDENSE_BUFS) 1
    set env(OF_RSZ_D0_ENABLE) 0
    catch { repair_timing -recover_power 50 } err_c
    if {$err_c ne ""} { puts "OF_ECO_WARN_CONDENSE: $err_c" }
    set env(OF_RSZ_CONDENSE_BUFS) 0
    of_eco_legalize
    read_spef -corner wc $spef_wc_si
    read_spef -corner bc $spef_bc_si
    of_eco_r2r_stat "POST_CONDENSE_ECO"
}

if {!$pwr_first && $pwr_en && $eco_mode ne "speed"} {
    of_safe_power_eco $pwr_min_sl $pwr_max_sw
    read_spef -corner wc $spef_wc_si
    read_spef -corner bc $spef_bc_si
    of_eco_r2r_stat "POST_SAFE_PWR"
}

lassign [of_eco_r2r_stat "PRE_HOLD_CHK"] _ _ _ hw_cur hnve_cur
if {$hw_cur < $hmargin || $hnve_cur > 0} {
    catch { repair_timing -hold -hold_margin $hmargin -max_utilization [expr {$max_util + 1}] -skip_gate_cloning } err_h
    if {$err_h ne ""} { puts "OF_ECO_WARN_HOLD: $err_h" }
    of_eco_legalize
    global_route -congestion_iterations 20 -allow_congestion
    read_spef -corner wc $spef_wc_si
    read_spef -corner bc $spef_bc_si
    of_eco_r2r_stat "POST_HOLD_ECO"
}

set elev_file [file join $out_dir "eco_elevate_nets.txt"]
if {$do_mt_ndr && [file exists [file join $script_dir "of_multitier_ndr.tcl"]]} {
    source [file join $script_dir "of_multitier_ndr.tcl"]
    set elevated_nets [of_apply_multitier_ndr -si_report $si_rpt_wc -out_elevate_file $elev_file]
} else {
    set elevated_nets [of_elevate_si_victims $si_rpt_wc $elev_n $upper_lyrs $elev_file]
}
if {[llength $elevated_nets] > 0} {
    set env(OF_GRT_ELEVATE_NETS_FILE) $elev_file
    set env(OF_GRT_ELEVATE_MIN_LAYER) $elev_min_l
}

check_placement -verbose
if {$incr_rt} {
    # Surgical incremental ECO reroute: skip same-pin-geometry swaps, strip & reroute ONLY dirty nets + halo
    set _db [ord::get_db]
    set _blk [ord::get_db_block]
    set _dbu [$_blk getDbUnitsPerMicron]
    set _hdbu [expr {int(round($halo_um * $_dbu))}]
    set dirty_boxes {}
    array set halo_map {}
    foreach _en $elevated_nets { set halo_map($_en) 1 }
    foreach _i [$_blk getInsts] {
        set _nm [$_i getName]
        set _bb [$_i getBBox]
        set _m [$_i getMaster]
        set _sig "[$_m getName]|[$_bb xMin]|[$_bb yMin]|[$_bb xMax]|[$_bb yMax]"
        if {![info exists pre_inst_sig($_nm)] || $pre_inst_sig($_nm) ne $_sig} {
            if {[info exists pre_inst_sig($_nm)]} {
                lassign [split $pre_inst_sig($_nm) "|"] _om _ox0 _oy0 _ox1 _oy1
                if {$_ox0 == [$_bb xMin] && $_oy0 == [$_bb yMin] && $_ox1 == [$_bb xMax] && $_oy1 == [$_bb yMax]} {
                    if {[of_same_pin_geometry [$_db findMaster $_om] $_m]} continue
                }
            }
            lappend dirty_boxes [list \
                [expr {[$_bb xMin] - $_hdbu}] [expr {[$_bb yMin] - $_hdbu}] \
                [expr {[$_bb xMax] + $_hdbu}] [expr {[$_bb yMax] + $_hdbu}]]
            foreach _it [$_i getITerms] {
                set _n [$_it getNet]
                if {$_n ne "NULL" && [$_n getSigType] ne "POWER" && [$_n getSigType] ne "GROUND"} {
                    set halo_map([$_n getName]) 1
                }
            }
        }
    }
    foreach _i [$_blk getInsts] {
        set _bb [$_i getBBox]
        set ix0 [$_bb xMin]; set iy0 [$_bb yMin]; set ix1 [$_bb xMax]; set iy1 [$_bb yMax]
        foreach _b $dirty_boxes {
            lassign $_b bx0 by0 bx1 by1
            if {$ix0 <= $bx1 && $ix1 >= $bx0 && $iy0 <= $by1 && $iy1 >= $by0} {
                foreach _it [$_i getITerms] {
                    set _n [$_it getNet]
                    if {$_n ne "NULL" && [$_n getSigType] ne "POWER" && [$_n getSigType] ne "GROUND"} {
                        set halo_map([$_n getName]) 1
                    }
                }
                break
            }
        }
    }
    set halo_file [file join $out_dir "eco_halo_nets.txt"]
    set fh [open $halo_file w]
    set n_stripped 0
    foreach _nn [array names halo_map] {
        puts $fh $_nn
        set _net [$_blk findNet $_nn]
        if {$_net ne "NULL"} {
            set _w [$_net getWire]
            if {$_w ne "NULL"} { odb::dbWire_destroy $_w; incr n_stripped }
        }
    }
    close $fh
    set env(OF_DRT_ECO_INCR) 1
    set env(OF_DRT_ECO_HALO_NETS_FILE) $halo_file
    puts "OF_ECO_SURGICAL_HALO: halo_nets=[array size halo_map] stripped=$n_stripped halo=${halo_um}um"
    global_route -congestion_iterations 40 -allow_congestion
    detailed_route -output_drc route.drc -droute_end_iter $drt_iters -verbose 1
} else {
    of_strip_signal_wires
    global_route -congestion_iterations 50 -allow_congestion
    detailed_route -output_drc route.drc -droute_end_iter $drt_iters -verbose 1
}
set n_drvs [detailed_route_num_drvs]
puts "OPENROAD_DRVS=$n_drvs"

of_portfix_and_clean
report_design_area > area.rpt
write_def routed.def
write_verilog routed.v
write_db routed.odb

set dt [expr {[clock seconds] - $t0}]
puts "OF_POSTROUTE_ECO_DONE mode=$eco_mode drvs=$n_drvs time=${dt}s"
exit
