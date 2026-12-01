# Central Vivado project configuration.
# Edit these values for your project.

# Project ----------------------------------------------------------------------
set project_name "fir_kcu105"
set top_module   "fir_axis_kcu105"
set sim_top      "fir_axis_tb"
set jobs         8

# Target device / board --------------------------------------------------------
# FPGA part is always specified explicitly so the project can also be built on
# machines where the optional board files are not installed.
# Example:
#   set fpga_part "xc7a35tcsg324-1"
set fpga_part "xcku040-ffva1156-2-e"

# Optional Vivado board-part identifier.
# Leave this empty ("") for a custom board / part-only project.
#
# Examples:
#   Digilent Arty A7-35T (example only; use the version installed in Vivado):
#     set board_part "digilentinc.com:arty-a7-35:part0:1.1"
#
# To discover board parts installed in your Vivado installation, open the
# Vivado Tcl Console and run:
#   get_board_parts
#   get_board_parts -filter {NAME =~ "*arty*"}
#
# IMPORTANT:
# When BOARD_PART is set, Vivado automatically targets the FPGA part associated
# with that board. If it differs from fpga_part, the board's FPGA part wins.
set board_part "xilinx.com:kcu105:part0:1.7"
