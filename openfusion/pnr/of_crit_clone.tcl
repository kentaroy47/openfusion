# =============================================================================
# of_crit_clone.tcl — OpenFusion PDK-Agnostic Spatial Critical Driver Cloner
#   (100% Pure-OSS, Liberty-Generic, OpenDB-Transactional Rollback, LEC Exact)
#
# Identifies high-fanout critical single-output combinational drivers
# (via Liberty `is_sequential == 0 && is_clock_gate == 0` — zero hardcoded
# cell-name prefixes!), partitions sinks spatially along the dominant span axis,
# creates an identical parallel clone placed near the second sink centroid
# (clamped near the original driver to keep input wirelength short), and commits
# ONLY when live OpenSTA timing improves under a strict global hold floor.
#
# Usage inside OpenROAD Tcl:
#   source openfusion/pnr/of_crit_clone.tcl
#   of_clone_crit_drivers -slack_thresh 0.05 -min_fanout 8 -max_trials 30 -rc_mode -global_routing
# =============================================================================

if {![info exists ::_of_clone_seq]} { set ::_of_clone_seq 0 }

proc _of_cl_sinks_worst_slk {pnames} {
    set w 1e9
    foreach pn $pnames {
        set sp [get_pins -quiet $pn]
        if {[llength $sp] == 0} continue
        if {![catch {set s [get_property [lindex $sp 0] slack_max]}]} {
            if {$s < $w} { set w $s }
        }
    }
    return $w
}

proc _of_cl_connect {inst mterm_name net} {
    set it [$inst findITerm $mterm_name]
    if {$it ne "NULL"} {
        if {[$it getModNet] ne "NULL"} { $it disconnectDbModNet }
        $it connect $net
    }
}

proc of_clone_crit_drivers {args} {
    array set opt {
        -slack_thresh   0.05
        -min_fanout     8
        -max_trials     30
        -max_inputs     4
        -clamp_um       18.0
        -hold_floor_ns  0.020
        -rc_mode        "-placement"
    }
    foreach {k v} $args {
        if {![info exists opt($k)]} {
            error "of_clone_crit_drivers: unknown option $k"
        }
        set opt($k) $v
    }

    set blk [ord::get_db_block]
    set dbu [expr {double([$blk getDbUnitsPerMicron])}]
    worst_slack -max
    set h_init [worst_slack -min]
    set hfloor [expr {min($opt(-hold_floor_ns), $h_init)}]

    set cands {}
    foreach inst [$blk getInsts] {
        if {[$inst isDoNotTouch]} continue
        set m [$inst getMaster]
        if {[$m getType] ne "CORE"} continue
        set iname [$inst getName]
        if {[regexp {(clkbuf_|delaybuf_|hold[0-9]+|of_cl_)} $iname]} continue

        # PDK-agnostic Liberty check: combinational non-clock-gate standard cells only
        set sinst [get_cells -quiet $iname]
        if {[llength $sinst] == 0} continue
        set lcs [get_lib_cells -of_objects [lindex $sinst 0]]
        if {[llength $lcs] == 0} continue
        set lc0 [lindex $lcs 0]
        if {[get_property $lc0 is_sequential] || [get_property $lc0 is_clock_gate]} continue

        set in_its {}; set out_its {}
        foreach it [$inst getITerms] {
            set st [[$it getMTerm] getSigType]
            if {$st eq "POWER" || $st eq "GROUND"} continue
            if {[$it getIoType] eq "INPUT"}  { lappend in_its $it }
            if {[$it getIoType] eq "OUTPUT"} { lappend out_its $it }
        }
        if {[llength $out_its] != 1} continue
        if {[llength $in_its] < 1 || [llength $in_its] > $opt(-max_inputs)} continue

        set oit [lindex $out_its 0]
        set onet [$oit getNet]
        if {$onet eq "NULL" || [$onet getSigType] ne "SIGNAL" || [$onet isDoNotTouch]} continue
        if {[llength [$onet getBTerms]] > 0} continue

        set fo [expr {[llength [$onet getITerms]] - 1}]
        if {$fo < $opt(-min_fanout)} continue

        set in_ok 1
        foreach iit $in_its {
            set inet [$iit getNet]
            if {$inet eq "NULL" || [$inet getSigType] ne "SIGNAL"} { set in_ok 0; break }
        }
        if {!$in_ok} continue

        set sp [get_pins -quiet "${iname}/[[$oit getMTerm] getName]"]
        if {[llength $sp] == 0} continue
        set slk 9.0
        catch { set slk [get_property [lindex $sp 0] slack_max] }
        if {$slk >= $opt(-slack_thresh) || $slk < -1e4} continue

        lappend cands [list [expr {$slk - 0.005 * $fo}] $slk $fo $iname]
    }

    set ordered [lrange [lsort -real -increasing -index 0 $cands] 0 [expr {$opt(-max_trials) - 1}]]

    set n_cloned 0
    set cur_w [worst_slack -max]
    set cur_t [total_negative_slack -max]
    set cur_h [worst_slack -min]
    set need_rc_sync 0

    foreach rec $ordered {
        lassign $rec _ _ _ iname
        set inst [$blk findInst $iname]
        if {$inst eq "NULL" || [$inst isDoNotTouch]} continue
        set m [$inst getMaster]
        set oit [$inst getFirstOutput]
        if {$oit eq "NULL"} continue
        set onet [$oit getNet]
        if {$onet eq "NULL" || [llength [$onet getBTerms]] > 0} continue

        set sinks {}; set all_pnames {}
        set x0 1e18; set x1 -1e18; set y0 1e18; set y1 -1e18
        foreach lit [$onet getITerms] {
            if {[$lit getIoType] ne "INPUT"} continue
            set linst [$lit getInst]
            set pnm "[$linst getName]/[[$lit getMTerm] getName]"
            lappend all_pnames $pnm
            set sl 9.0
            set sp [get_pins -quiet $pnm]
            if {[llength $sp] > 0} { catch { set sl [get_property [lindex $sp 0] slack_max] } }
            set bb [$linst getBBox]
            set cx [expr {([$bb xMin] + [$bb xMax]) * 0.5}]
            set cy [expr {([$bb yMin] + [$bb yMax]) * 0.5}]
            if {$cx < $x0} { set x0 $cx }; if {$cx > $x1} { set x1 $cx }
            if {$cy < $y0} { set y0 $cy }; if {$cy > $y1} { set y1 $cy }
            lappend sinks [list $sl $cx $cy $lit]
        }
        set n_sinks [llength $sinks]
        if {$n_sinks < $opt(-min_fanout)} continue

        set w0 $cur_w; set t0 $cur_t; set h0 $cur_h
        set pslk0 [_of_cl_sinks_worst_slk $all_pnames]
        if {$pslk0 >= $opt(-slack_thresh)} continue

        # Spatial 2-way split along longer sink span axis
        set dx [expr {$x1 - $x0}]; set dy [expr {$y1 - $y0}]
        set sort_idx [expr {$dx >= $dy ? 1 : 2}]
        set sorted_sinks [lsort -real -increasing -index $sort_idx $sinks]
        set half [expr {$n_sinks / 2}]
        set groupB [lrange $sorted_sinks $half end]
        if {[llength $groupB] < 3} continue

        # Clamp clone centroid within +-clamp_um of original driver
        set iloc [$inst getLocation]
        set ix [lindex $iloc 0]; set iy [lindex $iloc 1]; set iori [$inst getOrient]
        set bx 0.0; set by 0.0
        foreach s $groupB {
            set bx [expr {$bx + [lindex $s 1]}]
            set by [expr {$by + [lindex $s 2]}]
        }
        set bx [expr {int($bx / [llength $groupB])}]
        set by [expr {int($by / [llength $groupB])}]
        set lim [expr {int($opt(-clamp_um) * $dbu)}]
        if {$bx > $ix + $lim} { set bx [expr {$ix + $lim}] }
        if {$bx < $ix - $lim} { set bx [expr {$ix - $lim}] }
        if {$by > $iy + $lim} { set by [expr {$iy + $lim}] }
        if {$by < $iy - $lim} { set by [expr {$iy - $lim}] }

        incr ::_of_clone_seq
        set cl_name "of_cl_${::_of_clone_seq}"
        while {[$blk findInst $cl_name] ne "NULL"} {
            incr ::_of_clone_seq
            set cl_name "of_cl_${::_of_clone_seq}"
        }
        set cn_name "${cl_name}_n"

        set in_pairs {}
        foreach iit [$inst getITerms] {
            if {[$iit getIoType] eq "INPUT" && [$iit getNet] ne "NULL"} {
                lappend in_pairs [list [[$iit getMTerm] getName] [$iit getNet]]
            }
        }
        set opname [[$oit getMTerm] getName]

        odb::dbDatabase_beginEco $blk
        set cnet [odb::dbNet_create $blk $cn_name]
        set cinst [odb::dbInst_create $blk $m $cl_name]
        $cinst setOrient $iori
        $cinst setLocation $bx $by
        $cinst setPlacementStatus PLACED
        foreach ip $in_pairs { _of_cl_connect $cinst [lindex $ip 0] [lindex $ip 1] }
        _of_cl_connect $cinst $opname $cnet
        foreach s $groupB {
            set lit [lindex $s 3]
            if {[$lit getModNet] ne "NULL"} { $lit disconnectDbModNet }
            $lit disconnect
            $lit connect $cnet
        }

        estimate_parasitics $opt(-rc_mode)
        set w1 [worst_slack -max]
        set t1 [total_negative_slack -max]
        set h1 [worst_slack -min]
        set pslk1 [_of_cl_sinks_worst_slk $all_pnames]

        set accept 0
        if {$h1 >= $hfloor && $w1 >= $w0 - 0.0005 && $t1 >= $t0 - 0.020} {
            if {$w1 > $w0 + 0.0005} {
                set accept 1
            } elseif {$pslk1 > $pslk0 + 0.015 && $t1 >= $t0 - 0.015} {
                set accept 1
            } elseif {$t1 > $t0 + 0.030 && $pslk1 >= $pslk0 + 0.005} {
                set accept 1
            }
        }

        if {$accept} {
            odb::dbDatabase_commitEco $blk
            set cur_w $w1; set cur_t $t1; set cur_h $h1; set need_rc_sync 0
            incr n_cloned
            puts [format "OF_CRIT_CLONE: %s %s (fo=%d->%d+%d) | pin %+.3f->%+.3f (d=%+.0fps) | WNS %+.4f->%+.4f TNS %.2f->%.2f Hold=%+.4f" \
                [lindex [split $iname /] end] [$m getName] $n_sinks \
                [expr {$n_sinks - [llength $groupB]}] [llength $groupB] \
                $pslk0 $pslk1 [expr {($pslk1 - $pslk0) * 1000.0}] $w0 $w1 $t0 $t1 $h1]
            flush stdout
        } else {
            odb::dbDatabase_undoEco $blk
            set need_rc_sync 1
        }
    }
    if {$need_rc_sync} { estimate_parasitics $opt(-rc_mode) }
    puts [format "OF_CRIT_CLONE_SUMMARY: cloned=%d/%d" $n_cloned [llength $ordered]]
    flush stdout
    return $n_cloned
}
