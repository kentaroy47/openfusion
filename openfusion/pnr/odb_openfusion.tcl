# =============================================================================
# odb_openfusion.tcl — Pure-OSS OpenDB Physical Optimization Helpers (SKY130HD defaults)
#   1) of_sky130_clean_serial_buffers: removes pathological RSZ serial buffer chains
#   2) of_sky130_spatial_icg_opt: centroid co-placement + fanout/HPWL-calibrated
#      dlclkp_{1,2,4}/sdlclkp_{1,2,4} sizing + direct-ICG skip-net list for CTS
#   3) of_sky130_downsize_clkbufs: bottom-up post-CTS sky130_fd_sc_hd__clkbuf_*
#      slew-targeted downsizing (Tcl fallback for stock OpenROAD binaries)
# =============================================================================

proc _of_sky130_xy_um {inst dbu} {
    set loc [$inst getLocation]
    return [list [expr {double([lindex $loc 0]) / $dbu}] [expr {double([lindex $loc 1]) / $dbu}]]
}

proc _of_sky130_hpwl_pts {pts} {
    if {[llength $pts] < 2} { return 0.0 }
    set xmin 1e18; set xmax -1e18; set ymin 1e18; set ymax -1e18
    foreach p $pts {
        lassign $p x y
        if {$x < $xmin} { set xmin $x }
        if {$x > $xmax} { set xmax $x }
        if {$y < $ymin} { set ymin $y }
        if {$y > $ymax} { set ymax $y }
    }
    return [expr {($xmax - $xmin) + ($ymax - $ymin)}]
}

proc of_sky130_clean_serial_buffers {{max_span_um 90.0}} {
    set block [ord::get_db_block]
    set dbu [expr {double([$block getDbUnitsPerMicron])}]
    set total_removed 0
    set rebuf_removed 0

    for {set pass 0} {$pass < 80} {incr pass} {
        set pass_rm 0
        foreach inst [$block getInsts] {
            set name [$inst getName]
            if {[regexp {(clkbuf|delaybuf|hold|cts|icg|dlclkp)} $name]} continue
            set is_rebuf [regexp {(^|/)rebuffer[0-9]+$} $name]
            set is_rsz_buf [regexp {(^|/)(rebuffer|place|wire|load_slew|max_cap|split)[0-9]+$} $name]
            if {!$is_rsz_buf} continue

            set mname [[$inst getMaster] getName]
            if {![regexp {^sky130_fd_sc_hd__(buf|clkbuf|bufbuf)_[0-9]+$} $mname]} continue

            set it_in  [$inst findITerm "A"]
            set it_out [$inst findITerm "X"]
            if {$it_in eq "NULL" || $it_out eq "NULL"} continue
            set net_in  [$it_in getNet]
            set net_out [$it_out getNet]
            if {$net_in eq "NULL" || $net_out eq "NULL" || $net_in eq $net_out} continue
            if {[$net_in getSigType] ne "SIGNAL" || [$net_out getSigType] ne "SIGNAL"} continue
            if {[llength [$net_in getBTerms]] > 0 || [llength [$net_out getBTerms]] > 0} continue

            set sinks {}
            foreach it [$net_out getITerms] {
                if {$it ne $it_out} { lappend sinks $it }
            }
            if {[llength $sinks] != 1} continue
            set s_it [lindex $sinks 0]
            set s_inst [$s_it getInst]
            set s_name [$s_inst getName]
            set s_mname [[$s_inst getMaster] getName]

            if {[regexp {(clkbuf|delaybuf|hold|cts|icg|dlclkp)} $s_name]} continue
            if {![regexp {^sky130_fd_sc_hd__(buf|clkbuf|bufbuf)_[0-9]+$} $s_mname]} continue

            set drv_xy [_of_sky130_xy_um $inst $dbu]
            foreach it [$net_in getITerms] {
                if {[$it getIoType] eq "OUTPUT"} {
                    set drv_xy [_of_sky130_xy_um [$it getInst] $dbu]
                    break
                }
            }
            set snk_xy [_of_sky130_xy_um $s_inst $dbu]
            set dist [expr {abs([lindex $drv_xy 0] - [lindex $snk_xy 0]) + abs([lindex $drv_xy 1] - [lindex $snk_xy 1])}]

            if {!$is_rebuf && $dist > $max_span_um} continue

            catch { $s_it disconnectDbModNet }
            $s_it disconnect
            $s_it connect $net_in
            catch { $it_in disconnectDbModNet }
            catch { $it_out disconnectDbModNet }
            $it_in disconnect
            $it_out disconnect
            odb::dbInst_destroy $inst
            odb::dbNet_destroy $net_out
            incr pass_rm
            incr total_removed
            if {$is_rebuf} { incr rebuf_removed }
        }
        if {$pass_rm == 0} break
    }
    puts "OF_SKY130_CLEAN_SERIAL_BUFFERS: removed=$total_removed (rebuffer=$rebuf_removed) passes=$pass"
    return $total_removed
}

proc _of_sky130_icg_net_sinks {q_net dbu} {
    set sinks {}
    foreach it [$q_net getITerms] {
        if {[$it getIoType] ne "INPUT"} continue
        set si [$it getInst]
        set mn [[$si getMaster] getName]
        if {[regexp {__(dlclkp|sdlclkp|clkbuf|clkinv|buf)_} $mn]} {
            return [list 0 {}]
        }
        lassign [_of_sky130_xy_um $si $dbu] x y
        lappend sinks [list $it $x $y]
    }
    return [list 1 $sinks]
}

proc of_sky130_spatial_icg_opt {{direct_max_fo 64} {direct_max_cap_ff 180.0}} {
    # Move each SKY130HD dlclkp_*/sdlclkp_* to the spatial centroid of its FF tray,
    # size drive strength (_1 / _2 / _4) to real FF+wire cap, and return direct-ICG
    # nets to skip redundant sub-ICG CTS buffering.
    set db    [ord::get_db]
    set block [ord::get_db_block]
    set dbu   [expr {double([$block getDbUnitsPerMicron])}]
    set core  [$block getCoreArea]
    set cxmin [expr {[$core xMin] / $dbu + 4.0}]
    set cxmax [expr {[$core xMax] / $dbu - 4.0}]
    set cymin [expr {[$core yMin] / $dbu + 4.0}]
    set cymax [expr {[$core yMax] / $dbu - 4.0}]

    set n_icg 0
    set pre_hpwl_sum 0.0
    set post_hpwl_sum 0.0
    set resized 0
    set direct_skip_nets {}
    array set hist {}

    foreach inst [$block getInsts] {
        set mname [[$inst getMaster] getName]
        if {![regexp {^(sky130_fd_sc_hd__(?:s?dlclkp))_[0-9]+$} $mname -> prefix]} continue
        set q_it [$inst findITerm "GCLK"]
        if {$q_it eq "NULL"} continue
        set q_net [$q_it getNet]
        if {$q_net eq "NULL"} continue

        lassign [_of_sky130_icg_net_sinks $q_net $dbu] ok sinks
        set fo [llength $sinks]
        if {!$ok || $fo == 0} continue

        incr n_icg
        lassign [_of_sky130_xy_um $inst $dbu] ox oy
        set pts_pre [list [list $ox $oy]]
        set sx 0.0; set sy 0.0; set pts_snk {}
        foreach s $sinks {
            lassign $s _ x y
            set sx [expr {$sx + $x}]
            set sy [expr {$sy + $y}]
            lappend pts_pre [list $x $y]
            lappend pts_snk [list $x $y]
        }
        set pre_h [_of_sky130_hpwl_pts $pts_pre]
        set pre_hpwl_sum [expr {$pre_hpwl_sum + $pre_h}]

        set cx [expr {$sx / double($fo)}]
        set cy [expr {$sy / double($fo)}]
        if {$cx < $cxmin} { set cx $cxmin }; if {$cx > $cxmax} { set cx $cxmax }
        if {$cy < $cymin} { set cy $cymin }; if {$cy > $cymax} { set cy $cymax }

        $inst setLocation [expr {int(round($cx * $dbu))}] [expr {int(round($cy * $dbu))}]
        $inst setPlacementStatus PLACED

        lappend pts_snk [list $cx $cy]
        set post_h [_of_sky130_hpwl_pts $pts_snk]
        set post_hpwl_sum [expr {$post_hpwl_sum + $post_h}]

        # SKY130HD: ~1.8 fF/FF CLK pin + ~0.22 fF/um coupled routed wire cap
        set c_est_ff [expr {$fo * 1.85 + $post_h * 0.22}]
        if {$c_est_ff <= 35.0} {
            set tgt "${prefix}_1"
        } elseif {$c_est_ff <= 85.0} {
            set tgt "${prefix}_2"
        } else {
            set tgt "${prefix}_4"
        }
        set tm [$db findMaster $tgt]
        if {$tm ne "NULL" && $tgt ne $mname} {
            $inst swapMaster $tm
            incr resized
        } else {
            set tgt $mname
        }
        if {![info exists hist($tgt)]} { set hist($tgt) 0 }
        incr hist($tgt)

        if {$fo <= $direct_max_fo && $c_est_ff <= $direct_max_cap_ff} {
            set qn_sta [string map {\\[ [ \\] ]} [$q_net getName]]
            lappend direct_skip_nets $qn_sta
        }
    }

    set pre_avg  [expr {$n_icg > 0 ? $pre_hpwl_sum / double($n_icg) : 0.0}]
    set post_avg [expr {$n_icg > 0 ? $post_hpwl_sum / double($n_icg) : 0.0}]
    set dpct     [expr {$pre_avg > 0 ? 100.0 * ($post_avg - $pre_avg) / $pre_avg : 0.0}]
    set hparts {}
    foreach k [lsort [array names hist]] { lappend hparts "${k}:$hist($k)" }
    puts [format "OF_SKY130_SPATIAL_ICG: icgs=%d avg_hpwl=%.1f->%.1f um (%+.1f%%) resized=%d (%s) direct_skip=%d/%d" \
        $n_icg $pre_avg $post_avg $dpct $resized [join $hparts ","] [llength $direct_skip_nets] $n_icg]
    return $direct_skip_nets
}

proc of_sky130_downsize_clkbufs {} {
    # Bottom-up post-CTS sizing of sky130_fd_sc_hd__clkbuf_{1,2,4,8,16} to match
    # real downstream pin + coupled wire cap (keeps crisp <=220 ps TT slew while
    # eliminating over-buffered clkbuf_16/8 on light leaf clusters).
    set db    [ord::get_db]
    set block [ord::get_db_block]
    set dbu   [expr {double([$block getDbUnitsPerMicron])}]

    set drv_before 0
    foreach inst [$block getInsts] {
        set iname [$inst getName]
        if {![string match "*clkbuf*" $iname] && ![string match "*delaybuf*" $iname]} continue
        set mn [[$inst getMaster] getName]
        if {[regexp {clkbuf_([0-9]+)$} $mn -> d]} { incr drv_before $d }
    }

    set resized 0
    for {set pass 0} {$pass < 2} {incr pass} {
        foreach inst [$block getInsts] {
            if {[$inst isDoNotTouch]} continue
            set iname [$inst getName]
            if {![string match "*clkbuf*" $iname]} continue
            if {[string match "*clkbuf_ccd*" $iname]} continue
            set mn [[$inst getMaster] getName]
            if {![regexp {^sky130_fd_sc_hd__clkbuf_([0-9]+)$} $mn -> cur_d]} continue
            if {$cur_d <= 1} continue

            set out_it [$inst findITerm "X"]
            if {$out_it eq "NULL"} continue
            set net [$out_it getNet]
            if {$net eq "NULL"} continue

            set pin_cap_ff 0.0
            set pts {}
            foreach it [$net getITerms] {
                set si [$it getInst]
                lappend pts [_of_sky130_xy_um $si $dbu]
                if {[$it getIoType] ne "INPUT"} continue
                set smn [[$si getMaster] getName]
                if {[regexp {clkbuf_([0-9]+)$} $smn -> sd]} {
                    set pin_cap_ff [expr {$pin_cap_ff + 2.2 * $sd}]
                } elseif {[regexp {dlclkp_([0-9]+)$} $smn -> sd]} {
                    set pin_cap_ff [expr {$pin_cap_ff + 4.5}]
                } else {
                    set pin_cap_ff [expr {$pin_cap_ff + 1.85}]
                }
            }
            set hpwl [_of_sky130_hpwl_pts $pts]
            set c_ff [expr {$pin_cap_ff + $hpwl * 0.22}]

            if {$c_ff <= 25.0} {
                set tgt_d 1
            } elseif {$c_ff <= 55.0} {
                set tgt_d 2
            } elseif {$c_ff <= 115.0} {
                set tgt_d 4
            } elseif {$c_ff <= 230.0} {
                set tgt_d 8
            } else {
                set tgt_d 16
            }
            if {$tgt_d < $cur_d} {
                set tm [$db findMaster "sky130_fd_sc_hd__clkbuf_${tgt_d}"]
                if {$tm ne "NULL"} {
                    $inst swapMaster $tm
                    incr resized
                }
            }
        }
    }

    set drv_after 0
    foreach inst [$block getInsts] {
        set iname [$inst getName]
        if {![string match "*clkbuf*" $iname] && ![string match "*delaybuf*" $iname]} continue
        set mn [[$inst getMaster] getName]
        if {[regexp {clkbuf_([0-9]+)$} $mn -> d]} { incr drv_after $d }
    }
    puts [format "OF_SKY130_DOWNSIZE_CLKBUFS: resized=%d total_clkbuf_drive %d -> %d" $resized $drv_before $drv_after]
    return $resized
}
