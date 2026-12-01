## Configuration bank voltage (bank 0).
##
## NOTE: Not part of the Vivado tutorial video. Added afterwards to clear the
## DRC warning CFGBVS-1 ("Missing CFGBVS and CONFIG_VOLTAGE Design Properties").
##
## These two properties do not change the logic. They tell Vivado how the
## board powers the FPGA's configuration bank, so the DRC can check that the
## I/O standards used in bank 0 and the configuration pins are compatible with
## that voltage:
##   CFGBVS          - level of the CFGBVS pin on the board. On the KCU105 it is
##                     tied to GND, which means bank 0 runs at 1.8 V (or 1.5 V).
##   CONFIG_VOLTAGE  - the VCCO_0 supply voltage of bank 0: 1.8 V on the KCU105.
set_property CFGBVS GND [current_design]
set_property CONFIG_VOLTAGE 1.8 [current_design]
