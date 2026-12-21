# Jornada-20K Tang Nano 20K — complete Gowin build.
#
# Run from the repository root:
#   Linux:   gw_sh build.tcl
#   Windows: gw_sh.exe build.tcl
#
# This script runs synthesis, place-and-route and bitstream generation.
# A successful RTL simulation/lint is not a substitute for the reports emitted
# by this vendor flow.
open_project Jornada_20K.gprj

set_option -top_module jornada_sh7709s_top
set_option -output_base_name Jornada_20K
set_option -synthesis_tool gowinsynthesis
set_option -verilog_std sysv2017
set_option -rw_check_on_ram 1

set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -use_done_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_reconfign_as_gpio 1
set_option -use_i2c_as_gpio 1

# Run the complete Gowin flow (synthesis + place and route + bitstream).
run syn
