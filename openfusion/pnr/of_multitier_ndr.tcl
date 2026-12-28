# =============================================================================
# of_multitier_ndr.tcl — OpenFusion PDK-Agnostic Multi-Tier Wide-Spacing NDR
#   (100% Pure-OSS, 1W Multi-Track Spacing Hierarchy from Live odb::dbTech)
#
# Creates up to 4 standard-width (1W) multi-track spacing Non-Default Rules
# dynamically derived from the loaded technology LEF (width, spacing, pitch)
# so lower pin-escape layers keep default spacing while critical / high-SI
# victim nets receive tiered lateral crosstalk isolation on upper metal layers:
#
#   - Tier 0 (OF_SI_5S): 5-track spacing (4 empty tracks) on >= min_5s_layer
#   - Tier 1 (OF_SI_4S): 4-track spacing (3 empty tracks) on >= min_4s_layer
#   - Tier 2 (OF_SI_3S): 3-track spacing (2 empty tracks) on >= min_3s_layer
#   - Tier 3 (OF_SI_2S): 2-track spacing (1 empty track)  on >= min_2s_layer
#
# Usage inside OpenROAD Tcl:
#   source openfusion/pnr/of_multitier_ndr.tcl
#   of_apply_multitier_ndr \
#       -si_report ./pex_si/si_victims_wc.rpt \
#       -out_elevate_file ./eco_elevate_nets.txt \
#       -n5s 25 -n4s 80 -n3s 240 -n2s 1200 \
#       -min_5s_layer 5 -min_4s_layer 4 -min_3s_layer 4 -min_2s_layer 3
# =============================================================================

proc _of_ndr_find_net {blk name} {
    set n [$blk findNet $name]
    if {$n ne "NULL"} { return $n }
    # Handle escaped hierarchy separators (common on CTS clock trunk nets)
    set esc [string map {/ \\/} $name]
    if {$esc ne $name} {
        set n [$blk findNet $esc]
        if {$n ne "NULL"} { return $n }
    }
    set unesc [string map {\\/ /} $name]
    if {$unesc ne $name} {
        set n [$blk findNet $unesc]
        if {$n ne "NULL"} { return $n }
    }
    set unesc2 [string map {\\[ [ \\] ]} $name]
    if {$unesc2 ne $name} {
        set n [$blk findNet $unesc2]
        if {$n ne "NULL"} { return $n }
    }
    return "NULL"
}

proc _of_ndr_net_hpwl_um {net dbu} {
    set iterms [$net getITerms]
    if {[llength $iterms] < 2} { return 0.0 }
    set xmin 1e18; set xmax -1e18; set ymin 1e18; set ymax -1e18
    foreach it $iterms {
        set bb [[$it getInst] getBBox]
        set px [expr {([$bb xMin] + [$bb xMax]) * 0.5}]
        set py [expr {([$bb yMin] + [$bb yMax]) * 0.5}]
        if {$px < $xmin} { set xmin $px }; if {$px > $xmax} { set xmax $px }
        if {$py < $ymin} { set ymin $py }; if {$py > $ymax} { set ymax $py }
    }
    return [expr {(($xmax - $xmin) + ($ymax - $ymin)) / double($dbu)}]
}

proc _of_ndr_create_or_update_tier {blk tech name track_mult min_routing_idx max_routing_idx} {
    set ndr [$blk findNonDefaultRule $name]
    if {$ndr eq "NULL"} {
        set ndr [odb::dbTechNonDefaultRule_create $blk $name]
    }
    set r_idx 0
    foreach lyr [$tech getLayers] {
        if {[$lyr getType] ne "ROUTING"} continue
        incr r_idx
        set lr [$ndr getLayerRule $lyr]
        if {$lr eq "NULL"} {
            set lr [odb::dbTechLayerRule_create $ndr $lyr]
        }
        set w [$lyr getWidth]
        set sp_def [$lyr getSpacing]
        set pitch [$lyr getPitch]
        $lr setWidth $w
        if {$r_idx >= $min_routing_idx && ($max_routing_idx <= 0 || $r_idx <= $max_routing_idx) && $track_mult >= 2} {
            # Exact N-track spacing: (N * pitch - width) leaves (N - 1) empty tracks
            # while keeping standard 1W wire width (zero wide-wire via-rule penalty).
            set sp_wide [expr {$pitch > $w ? ($track_mult * $pitch - $w) : ($track_mult * $sp_def)}]
            if {$sp_wide < $sp_def} { set sp_wide $sp_def }
            $lr setSpacing $sp_wide
        } else {
            $lr setSpacing $sp_def
        }
    }
    return $ndr
}

proc of_apply_multitier_ndr {args} {
    array set opt {
        -si_report        ""
        -out_elevate_file ""
        -n5s              25
        -n4s              80
        -n3s              240
        -n2s              1200
        -min_5s_layer     5
        -min_4s_layer     4
        -min_3s_layer     4
        -min_2s_layer     3
        -max_wide_layer   0
        -hpwl_5s_min_um   10.0
        -slack_window_ns  0.35
        -max_paths        2000
        -max_fanout       48
        -protect_clocks   1
    }
    foreach {k v} $args {
        if {![info exists opt($k)]} {
            error "of_apply_multitier_ndr: unknown option $k"
        }
        set opt($k) $v
    }

    set db [ord::get_db]
    set tech [$db getTech]
    set blk [ord::get_db_block]
    set dbu [$blk getDbUnitsPerMicron]

    # Count routing layers so defaults adapt gracefully to 5-metal (e.g., SKY130HD) or 9-metal stacks
    set n_rlayers 0
    foreach lyr [$tech getLayers] {
        if {[$lyr getType] eq "ROUTING"} { incr n_rlayers }
    }
    set max_l [expr {$opt(-max_wide_layer) > 0 ? $opt(-max_wide_layer) : $n_rlayers}]
    set l5 [expr {min($opt(-min_5s_layer), $max_l)}]
    set l4 [expr {min($opt(-min_4s_layer), $max_l)}]
    set l3 [expr {min($opt(-min_3s_layer), $max_l)}]
    set l2 [expr {min($opt(-min_2s_layer), $max_l)}]

    set ndr5 [_of_ndr_create_or_update_tier $blk $tech "OF_SI_5S" 5 $l5 $max_l]
    set ndr4 [_of_ndr_create_or_update_tier $blk $tech "OF_SI_4S" 4 $l4 $max_l]
    set ndr3 [_of_ndr_create_or_update_tier $blk $tech "OF_SI_3S" 3 $l3 $max_l]
    set ndr2 [_of_ndr_create_or_update_tier $blk $tech "OF_SI_2S" 2 $l2 $max_l]

    # 1) Parse optional Miller-SI victim report (rank, slack, dC_si, C_cc, C_tot, ratio%, net)
    array set si_boost {}
    if {$opt(-si_report) ne "" && [file exists $opt(-si_report)]} {
        set fp [open $opt(-si_report) r]
        while {[gets $fp line] >= 0} {
            if {[regexp {^\s*(\d+)\s+([+-]?[0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+[0-9.]+%\s+(\S+)} \
                     $line -> _rank slk dc_si _ccc _ctot nname]} {
                if {$slk < $opt(-slack_window_ns) && $dc_si > 0.001} {
                    set si_boost($nname) $dc_si
                }
            }
        }
        close $fp
    }

    # 2) Score critical signal nets from live OpenSTA timing paths (reg-to-reg focus)
    array set net_score {}
    array set net_hits {}
    set paths [find_timing_paths -path_delay max \
        -from [all_registers -clock_pins] -to [all_registers -data_pins] \
        -group_path_count $opt(-max_paths) -slack_max $opt(-slack_window_ns)]
    foreach p $paths {
        set slk [get_property $p slack]
        set w_path [expr {max(0.05, $opt(-slack_window_ns) - $slk)}]
        foreach pt [get_property $p points] {
            set pin [get_property $pt pin]
            set net_obj [get_nets -quiet -of_objects $pin]
            if {[llength $net_obj] == 0} continue
            set nn [get_name [lindex $net_obj 0]]
            if {![info exists net_hits($nn)]} {
                set net_hits($nn) 1
                set net_score($nn) $w_path
            } else {
                incr net_hits($nn)
                if {$w_path > $net_score($nn)} { set net_score($nn) $w_path }
            }
        }
    }

    # Combine timing slack weight, logarithmic path coverage, and Miller-SI dC_si
    set cands {}
    array set all_names {}
    foreach nn [array names net_score] { set all_names($nn) 1 }
    foreach nn [array names si_boost]  { set all_names($nn) 1 }

    foreach nn [array names all_names] {
        set net [_of_ndr_find_net $blk $nn]
        if {$net eq "NULL"} continue
        if {[$net getSigType] ne "SIGNAL" || [$net isDoNotTouch]} continue
        set fo [expr {[llength [$net getITerms]] - 1}]
        if {$fo < 1 || $fo > $opt(-max_fanout)} continue
        set hpwl [_of_ndr_net_hpwl_um $net $dbu]
        set base_w [expr {[info exists net_score($nn)] ? $net_score($nn) : 0.05}]
        set hits   [expr {[info exists net_hits($nn)] ? $net_hits($nn) : 1}]
        set dcsi   [expr {[info exists si_boost($nn)] ? $si_boost($nn) : 0.0}]
        set score  [expr {$base_w * (1.0 + 0.35 * log(1.0 + $hits)) * (1.0 + 40.0 * $dcsi) * (1.0 + min(3.0, $hpwl / 25.0))}]
        lappend cands [list $score $hpwl $nn]
    }
    set cands [lsort -real -decreasing -index 0 $cands]

    # 3) Assign tiered NDRs cleanly without lower-layer congestion blowup
    set c5 0; set c4 0; set c3 0; set c2 0
    set elevated {}
    foreach rec $cands {
        lassign $rec _ hpwl nn
        set net [_of_ndr_find_net $blk $nn]
        if {$net eq "NULL"} continue
        if {$c5 < $opt(-n5s) && $hpwl >= $opt(-hpwl_5s_min_um)} {
            $net setNonDefaultRule $ndr5
            lappend elevated $nn
            incr c5
        } elseif {$c4 < $opt(-n4s)} {
            $net setNonDefaultRule $ndr4
            lappend elevated $nn
            incr c4
        } elseif {$c3 < $opt(-n3s)} {
            $net setNonDefaultRule $ndr3
            lappend elevated $nn
            incr c3
        } elseif {$c2 < $opt(-n2s)} {
            $net setNonDefaultRule $ndr2
            incr c2
        } else {
            break
        }
    }

    # Optional: protect high-fanout clock trunk nets with 4S spacing on upper layers
    set c_clk 0
    if {$opt(-protect_clocks)} {
        foreach net [$blk getNets] {
            if {[$net getSigType] ne "CLOCK"} continue
            set fo [expr {[llength [$net getITerms]] - 1}]
            if {$fo >= 16} {
                $net setNonDefaultRule $ndr4
                lappend elevated [$net getName]
                incr c_clk
            }
        }
    }

    if {$opt(-out_elevate_file) ne ""} {
        set fp [open $opt(-out_elevate_file) w]
        foreach nn $elevated { puts $fp $nn }
        close $fp
    }

    puts [format "OF_MULTITIER_NDR: 5S=%d(>=L%d) 4S=%d(>=L%d) 3S=%d(>=L%d) 2S=%d(>=L%d) clk4S=%d elevated=%d" \
        $c5 $l5 $c4 $l4 $c3 $l3 $c2 $l2 $c_clk [llength $elevated]]
    flush stdout
    return $elevated
}
