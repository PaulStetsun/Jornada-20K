// This file is replaced by tools/build_bootrom.sh during CI.
// It is a safe NOP fallback for source-only project checkouts before the
// generated SH7709 bring-up ROM has been committed.
module jornada_boot_rom (
    input  wire [25:0] address,
    output wire [31:0] data
);
    assign data = 32'h0009_0009;
endmodule
