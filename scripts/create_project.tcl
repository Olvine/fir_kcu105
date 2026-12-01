# Recreate the Vivado project from version-controlled sources.
# Usage:
#   vivado -mode batch -source scripts/create_project.tcl

set script_dir [file dirname [file normalize [info script]]]
set repo_dir   [file normalize "$script_dir/.."]
source "$script_dir/project_config.tcl"

# -----------------------------------------------------------------------------
# Configure repository Git hooks
# -----------------------------------------------------------------------------
if {[file isdirectory "$repo_dir/.git"]} {

    # Tell Git to use the repository-controlled hooks directory.
    if {[catch {
        exec git -C $repo_dir config core.hooksPath .githooks
    } git_output]} {
        puts "WARNING: Could not configure Git hooks: $git_output"
    } else {
        puts "INFO: Git hooks enabled from .githooks/"
    }

    # Ensure required scripts are executable on Linux/Unix.
    if {$tcl_platform(platform) eq "unix"} {

        set precommit_hook "$repo_dir/.githooks/pre-commit"
        set sync_script    "$repo_dir/scripts/sync_ip.py"
        set sync_bd_script "$repo_dir/scripts/sync_bd.py"

        if {[file exists $precommit_hook]} {
            catch {exec chmod +x $precommit_hook}
        }

        if {[file exists $sync_script]} {
            catch {exec chmod +x $sync_script}
        }

        if {[file exists $sync_bd_script]} {
            catch {exec chmod +x $sync_bd_script}
        }
    }
}


if {$fpga_part eq "" || $fpga_part eq "SET_YOUR_FPGA_PART_HERE"} {
    error "Set fpga_part in scripts/project_config.tcl before creating the project."
}

# Recursively collect files by extension without depending on shell globstar.
proc collect_files {root extensions} {
    set result {}
    if {![file isdirectory $root]} { return $result }
    foreach entry [glob -nocomplain -directory $root *] {
        if {[file isdirectory $entry]} {
            set result [concat $result [collect_files $entry $extensions]]
        } elseif {[lsearch -exact $extensions [string tolower [file extension $entry]]] >= 0} {
            lappend result [file normalize $entry]
        }
    }
    return $result
}

set build_root  "$repo_dir/build/vivado"
set project_dir "$build_root/$project_name"
set sync_script "$script_dir/sync_ip.py"
set sync_bd_script "$script_dir/sync_bd.py"

file mkdir $build_root

# -----------------------------------------------------------------------------
# Preserve AMD IP changes from an existing disposable Vivado project.
#
# Vivado works on project-local copies of AMD IP configuration files. Before
# recreating the build tree, export any new/modified .xci/.xcix files back to
# the version-controlled ip/amd directory.
# -----------------------------------------------------------------------------
if {[file exists "$project_dir/$project_name.xpr"]} {
    puts "INFO: Synchronizing AMD IP changes before recreating the project..."

    if {[catch {
        exec python3 $sync_script export --project-name $project_name
    } sync_output]} {
        error "AMD IP export failed. Existing Vivado project was NOT deleted.\n$sync_output"
    }

    if {$sync_output ne ""} {
        puts $sync_output
    }

    # Same for block designs: export Vivado edits back to bd/.
    puts "INFO: Synchronizing block-design changes before recreating the project..."

    if {[catch {
        exec python3 $sync_bd_script export --project-name $project_name
    } sync_output]} {
        error "Block-design export failed. Existing Vivado project was NOT deleted.\n$sync_output"
    }

    if {$sync_output ne ""} {
        puts $sync_output
    }
}

# The build tree is disposable. Remove it only after the IP export above has
# completed successfully. This also prevents stale/deleted IPs from surviving
# in an old <project>.srcs directory.
if {[file exists $project_dir]} {
    puts "INFO: Removing old Vivado build project: $project_dir"
    file delete -force $project_dir
}

# Recreate cleanly.
create_project $project_name $project_dir -part $fpga_part -force

# -----------------------------------------------------------------------------
# Import AMD IP configuration files into the project-local Vivado source tree.
#
# Authoritative copy:
#   ip/amd/
#
# Vivado working copy:
#   build/vivado/<project>/<project>.srcs/sources_1/ip/
#
# Generated IP products therefore stay under the disposable build tree instead
# of being generated next to the version-controlled XCI files.
# -----------------------------------------------------------------------------
puts "INFO: Importing AMD IP configuration files into the local Vivado project..."

if {[catch {
    exec python3 $sync_script import --project-name $project_name
} sync_output]} {
    close_project
    error "AMD IP import failed.\n$sync_output"
}

if {$sync_output ne ""} {
    puts $sync_output
}

# -----------------------------------------------------------------------------
# Import block-design source files into the project-local Vivado source tree.
#
# Authoritative copy:
#   bd/
#
# Vivado working copy:
#   build/vivado/<project>/<project>.srcs/sources_1/bd/
#
# Generated block-design products (ipshared, hdl, synth, wrapper, ...) therefore
# stay under the disposable build tree instead of being generated next to the
# version-controlled .bd files.
# -----------------------------------------------------------------------------
puts "INFO: Importing block-design files into the local Vivado project..."

if {[catch {
    exec python3 $sync_bd_script import --project-name $project_name
} sync_output]} {
    close_project
    error "Block-design import failed.\n$sync_output"
}

if {$sync_output ne ""} {
    puts $sync_output
}

# Optional board selection ------------------------------------------------------
# BOARD_PART is the full Vivado board-part identifier, for example:
#   vendor.com:board-name:part0:revision
#
# Setting BOARD_PART also causes Vivado to select the FPGA part associated with
# that board. This means a board/part mismatch is resolved in favor of the board.
if {$board_part ne ""} {
    set matched_board_parts [get_board_parts -quiet $board_part]
    if {[llength $matched_board_parts] == 0} {
        close_project
        error "Board part '$board_part' is not installed/known to this Vivado installation. Run 'get_board_parts' in the Vivado Tcl Console to see available board parts."
    }

    set_property BOARD_PART $board_part [current_project]

    set selected_part  [get_property PART [current_project]]
    set selected_board [get_property BOARD_PART [current_project]]
    puts "INFO: Target board: $selected_board"
    puts "INFO: FPGA part selected by Vivado: $selected_part"
} else {
    puts "INFO: No board_part configured; targeting FPGA part directly: [get_property PART [current_project]]"
}

# RTL -------------------------------------------------------------------------
set rtl_files [collect_files "$repo_dir/rtl" [list .v .sv .vhd .vhdl]]
if {[llength $rtl_files] > 0} { add_files -norecurse $rtl_files }

# Constraints -----------------------------------------------------------------
set xdc_files [collect_files "$repo_dir/constraints" [list .xdc]]
if {[llength $xdc_files] > 0} { add_files -fileset constrs_1 -norecurse $xdc_files }

# AMD/Xilinx IP configuration files -------------------------------------------
# Do NOT add XCI files directly from ip/amd. sync_ip.py has already copied them
# into the local Vivado project tree so all generated products remain local to
# build/vivado/.
set local_amd_ip_dir "$project_dir/$project_name.srcs/sources_1/ip"
# Only <ip>/<ip>.xci(x): deeper XCI files are sub-IPs Vivado generates from
# the top-level IP (DDR4 MicroBlaze MCS, PHY, block design) and must not be
# added as IPs of their own.
set xci_files {}
foreach ip_dir [lsort [glob -nocomplain -type d -directory $local_amd_ip_dir *]] {
    set ip_name [file tail $ip_dir]
    foreach ext {.xci .xcix} {
        set f "$ip_dir/$ip_name$ext"
        if {[file isfile $f]} { lappend xci_files [file normalize $f] }
    }
}
if {[llength $xci_files] > 0} {
    add_files -norecurse $xci_files
}

# Custom packaged IP repository -----------------------------------------------
# Custom IP remains a repository path and is not managed by sync_ip.py.
if {[file isdirectory "$repo_dir/ip/custom"]} {
    set_property ip_repo_paths [list "$repo_dir/ip/custom"] [current_project]
    update_ip_catalog
}

# Block designs ---------------------------------------------------------------
# Do NOT add .bd files directly from bd/. sync_bd.py has already copied them
# into the local Vivado project tree so all generated products remain local to
# build/vivado/.
#
# Each .bd gets a Vivado-generated HDL wrapper (<bd>_wrapper) inside the build
# tree, so no generated wrapper needs to be committed. A hand-maintained
# wrapper in rtl/ takes precedence (see bd/README.md); RTL is added above.
set local_bd_dir "$project_dir/$project_name.srcs/sources_1/bd"
set bd_files [collect_files $local_bd_dir [list .bd]]
foreach bd $bd_files {
    add_files -norecurse $bd
    set bd_name [file rootname [file tail $bd]]
    if {[llength [get_files -quiet "${bd_name}_wrapper.*"]] > 0} {
        puts "INFO: Using custom wrapper from rtl/ for $bd_name"
        continue
    }
    set wrapper [make_wrapper -files [get_files $bd] -top]
    add_files -norecurse $wrapper
    puts "INFO: Generated wrapper for $bd_name: $wrapper"
}

# Simulation ------------------------------------------------------------------
set sim_files [collect_files "$repo_dir/sim/tb" [list .v .sv .vhd .vhdl]]
if {[llength $sim_files] > 0} { add_files -fileset sim_1 -norecurse $sim_files }

set_property top $top_module [get_filesets sources_1]
set_property top $sim_top    [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "Project created: $project_dir/$project_name.xpr"
puts "Project target part: [get_property PART [current_project]]"
if {[get_property BOARD_PART [current_project]] ne ""} {
    puts "Project target board: [get_property BOARD_PART [current_project]]"
}
