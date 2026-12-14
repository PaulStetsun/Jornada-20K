// Simulation-only stand-ins for Gowin primitives and generated IP.
// They permit syntax/elaboration checks; they do NOT model PLL/serializer timing.
module Gowin_rPLL (
    input wire clkin, input wire reset,
    output wire clkout, output wire lock,
    output wire clkoutd, output wire clkoutd3, output wire clkoutp
);
    assign clkout = clkin;
    assign clkoutd = clkin;
    assign clkoutd3 = clkin;
    assign clkoutp = clkin;
    assign lock = !reset;
endmodule

module Gowin_rPLL2 (
    input wire clkin, input wire reset,
    output wire clkout, output wire lock
);
    assign clkout = clkin;
    assign lock = !reset;
endmodule

module Gowin_CLKDIV (
    input wire hclkin, input wire resetn,
    output wire clkout
);
    assign clkout = hclkin & resetn;
endmodule

module OSER10 (
    input wire PCLK, input wire FCLK, input wire RESET,
    input wire D0, input wire D1, input wire D2, input wire D3, input wire D4,
    input wire D5, input wire D6, input wire D7, input wire D8, input wire D9,
    output wire Q
);
    assign Q = RESET ? 1'b0 : D0;
endmodule

module ELVDS_OBUF (
    input wire I,
    output wire O,
    output wire OB
);
    assign O = I;
    assign OB = ~I;
endmodule
