# Tang Nano 20K / GW2AR-18C clock constraints.
#
# Board reference: 27 MHz oscillator on clk27M.
# SH7709 core PLL: 27 MHz * 12 / 5 = 64.8 MHz.
# SH7709 CKIO: core / 2 = 32.4 MHz.
# SDRAM receives CKIO sampled on the PLL's 180-degree CLKOUTP phase,
# providing approximately 7.716 ns of command/address setup time.
# HDMI PLL: 27 MHz * 14 / 3 = 126 MHz; Gowin DIV5 gives 25.2 MHz pixels.

create_clock -name clk27M -period 37.037 [get_ports {clk27M}]

# 64.8 MHz SH7709 architectural clock and its 180-degree phase companion.
create_generated_clock -name clk_core \
    -source [get_ports {clk27M}] -multiply_by 12 -divide_by 5 \
    [get_nets {clk_core}]
create_generated_clock -name clk_core_phase \
    -source [get_ports {clk27M}] -multiply_by 12 -divide_by 5 -phase 180 \
    [get_nets {clk_core_phase}]

# SH7709 CKIO is the core clock divided by two.
create_generated_clock -name bsc_ckio \
    -source [get_nets {clk_core}] -divide_by 2 \
    [get_nets {bsc_ckio}]

# The SDRAM output is the same CKIO waveform, sampled on CLKOUTP's
# opposite-phase edge. The resulting clock is 32.4 MHz.
create_generated_clock -name sdram_clk \
    -source [get_nets {clk_core_phase}] -divide_by 2 \
    [get_ports {O_sdram_clk}]

# HDMI serializer and pixel clock.
create_generated_clock -name clk_pixel_5x \
    -source [get_ports {clk27M}] -multiply_by 14 -divide_by 3 \
    [get_nets {clk_pixel_5x}]
create_generated_clock -name clk_pixel \
    -source [get_nets {clk_pixel_5x}] -divide_by 5 \
    [get_nets {clk_pixel}]
