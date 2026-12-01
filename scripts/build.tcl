# Full Project-Mode batch build.
# Usage:
#   vivado -mode batch -source scripts/build.tcl

set script_dir [file dirname [file normalize [info script]]]
set repo_dir   [file normalize "$script_dir/.."]
source "$script_dir/project_config.tcl"

# Build from a fresh, reproducible project. create_project.tcl also applies the
# optional BOARD_PART configured in project_config.tcl.
source "$script_dir/create_project.tcl"

puts "INFO: Building project '$project_name'"
puts "INFO: Target part : [get_property PART [current_project]]"
set active_board [get_property BOARD_PART [current_project]]
if {$active_board ne ""} {
    puts "INFO: Target board: $active_board"
} else {
    puts "INFO: Target board: <none - part-only project>"
}

launch_runs synth_1 -jobs $jobs
wait_on_run synth_1
set synth_status [get_property STATUS [get_runs synth_1]]
if {![string match "*Complete*" $synth_status]} {
    error "Synthesis failed or did not complete. Status: $synth_status"
}

launch_runs impl_1 -to_step write_bitstream -jobs $jobs
wait_on_run impl_1
set impl_status [get_property STATUS [get_runs impl_1]]
if {![string match "*Complete*" $impl_status]} {
    error "Implementation/bitstream generation failed or did not complete. Status: $impl_status"
}

open_run impl_1
source "$script_dir/reports.tcl"

set output_dir "$repo_dir/build/output"
file mkdir $output_dir
set impl_dir "$repo_dir/build/vivado/$project_name/$project_name.runs/impl_1"

# Copy the generated bitstream(s) and debug probes, if present.
foreach f [glob -nocomplain -directory $impl_dir *.bit] {
    file copy -force $f $output_dir
}
foreach f [glob -nocomplain -directory $impl_dir *.ltx] {
    file copy -force $f $output_dir
}

puts "Build completed. Reports: $repo_dir/build/reports ; outputs: $output_dir"
