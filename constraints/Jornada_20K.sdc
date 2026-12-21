# Tang Nano 20K / GW2AR-18C timing constraints for Jornada-20K.
# Matches Next186_SoC.sdc: keep clk_tmds + clk_pixel synchronous in one group so
# svo_tmds -> OSER10.D0..D9 is strictly timed by Gowin STA/PnR.
create_clock -name clk27M -period 37.037 -waveform {0 18.5185} [get_ports {clk27M}]
create_clock -name mcu_spi_sck -period 50.000 -waveform {0 25.000} [get_ports {mcu_spi_sck}]
create_clock -name clk_sdram -period 15.432 -waveform {0 7.716} [get_pins {u_core_pll/rpll_inst/CLKOUT}]
create_clock -name clk_cpu -period 40.404 -waveform {0 20.202} [get_pins {u_cpu_div/clkdiv_inst/CLKOUT}]
create_clock -name clk_tmds -period 2.694 -waveform {0 1.347} [get_pins {u_video_pll/rpll_inst/CLKOUT}]
create_clock -name clk_pixel -period 13.468 -waveform {0 6.734} [get_pins {u_video_div/clkdiv_inst/CLKOUT}]
create_clock -name rtc_clk -period 1000.000 -waveform {0 500.000} [get_nets {rtc_clk}]

# All inter-domain crossings use explicit 2-FF toggle/Gray handshakes or dual-clock BSRAMs.
set_clock_groups -asynchronous -group [get_clocks {clk27M}] -group [get_clocks {mcu_spi_sck}] -group [get_clocks {clk_sdram}] -group [get_clocks {clk_cpu}] -group [get_clocks {clk_tmds clk_pixel}] -group [get_clocks {rtc_clk}]
