# Generate implementation reports for impl_1.
#
# Report levels:
#   basic (default) - minimal sign-off set. Run automatically by build.tcl and
#                     CI. A failing report stops the build, as before.
#   full            - basic + extended analysis (clocks, CDC, power, QoR, ...).
#                     Run on demand. Extended reports only print a warning on
#                     failure and never stop a build.
#
# Usage:
#   Automatic  : sourced by build.tcl after impl_1 (basic)
#   Shell      : vivado -mode batch -source scripts/reports.tcl [-tclargs full]
#   Full build : vivado -mode batch -source scripts/build.tcl -tclargs full
#   GUI        : set report_level full; source scripts/reports.tcl
#
# If no design is open, the existing project and its completed impl_1 run are
# opened first; nothing is rebuilt. All reports go to build/reports/.

set script_dir [file dirname [file normalize [info script]]]
set repo_dir   [file normalize "$script_dir/.."]
source "$script_dir/project_config.tcl"

# Report level -----------------------------------------------------------------
# Priority: report_level variable (GUI), then -tclargs, then basic. The GUI
# variable is cleared after use so a later build is not silently "full".
if {[info exists report_level]} {
    set rpt_level $report_level
    unset report_level
} elseif {[info exists argv] && [llength $argv] > 0} {
    set rpt_level [lindex $argv 0]
} else {
    set rpt_level basic
}
if {$rpt_level ni {basic full}} {
    error "Unknown report level '$rpt_level'. Use 'basic' or 'full'."
}

# Open the implemented design if needed ----------------------------------------
if {[current_design -quiet] eq ""} {
    set xpr "$repo_dir/build/vivado/$project_name/$project_name.xpr"
    if {[current_project -quiet] eq ""} {
        if {![file exists $xpr]} {
            error "Project not found: $xpr. Run scripts/build.tcl first."
        }
        open_project $xpr
    }
    set impl_status [get_property STATUS [get_runs impl_1]]
    if {![regexp {^(route_design|write_bitstream) Complete} $impl_status]} {
        error "impl_1 is not routed (status: $impl_status). Run implementation first."
    }
    open_run impl_1
} elseif {[current_design] ne "impl_1"} {
    puts "WARNING: Current design is '[current_design]', not impl_1. Reports reflect that design."
}

set report_dir "$repo_dir/build/reports"
file mkdir $report_dir

# Basic reports ----------------------------------------------------------------
report_timing_summary -delay_type min_max -report_unconstrained -check_timing_verbose \
    -file "$report_dir/timing_summary.rpt"
report_utilization -hierarchical -file "$report_dir/utilization.rpt"
report_drc -file "$report_dir/drc.rpt"
report_methodology -file "$report_dir/methodology.rpt"
report_clock_interaction -file "$report_dir/clock_interaction.rpt"
report_route_status -file "$report_dir/route_status.rpt"

# Extended reports (full only) ---------------------------------------------------
# Each entry: output name, report command (without -file).
set extended_reports {
    clocks             {report_clocks}
    clock_networks     {report_clock_networks}
    cdc                {report_cdc}
    timing             {report_timing -max_paths 20 -sort_by group}
    min_pulse_width    {report_min_pulse_width}
    check_timing       {check_timing}
    io                 {report_io}
    control_sets       {report_control_sets}
    ram_utilization    {report_ram_utilization}
    clock_utilization  {report_clock_utilization}
    power              {report_power}
    qor_assessment     {report_qor_assessment}
    qor_suggestions    {report_qor_suggestions}
    design_analysis    {report_design_analysis}
    param              {report_param}
}

set failed_reports {}
if {$rpt_level eq "full"} {
    foreach {name cmd} $extended_reports {
        set out [file join $report_dir "$name.rpt"]
        if {[catch {uplevel #0 [linsert $cmd end -file $out]} err]} {
            puts "WARNING: Extended report '$name' failed: $err"
            lappend failed_reports $name
        }
    }
}

# Build/target summary ---------------------------------------------------------
# Record the actual part and board seen by Vivado. This is useful because when
# BOARD_PART is set, Vivado can change PART to match the board definition.
set summary_file "$report_dir/build_summary.rpt"
set fh [open $summary_file "w"]
puts $fh "Project      : $project_name"
puts $fh "Top module   : $top_module"
puts $fh "Vivado       : [version -short]"
puts $fh "Target part  : [get_property PART [current_project]]"

set active_board [get_property BOARD_PART [current_project]]
if {$active_board ne ""} {
    puts $fh "Target board : $active_board"
} else {
    puts $fh "Target board : <none - part-only project>"
}
puts $fh "Report level : $rpt_level"
puts $fh "Generated    : [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}]"
close $fh

puts "Reports ($rpt_level) generated in: $report_dir"
puts "Build summary: $summary_file"
if {[llength $failed_reports] > 0} {
    puts "WARNING: [llength $failed_reports] extended report(s) failed: [join $failed_reports {, }]"
}
