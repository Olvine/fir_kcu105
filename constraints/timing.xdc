## 125 MHz board oscillator; asynchronous button and LED outputs are not timed.
create_clock -period 8.000 -name clk_125mhz [get_ports clk_125mhz_p]
set_false_path -from [get_ports cpu_reset]
set_false_path -to [get_ports {led[*]}]
