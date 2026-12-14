`timescale 1ns/1ps
module tb_jornada_boot_rom;
    reg [25:0] address = 26'h0000004;
    wire [31:0] data;

    jornada_boot_rom dut (
        .address(address),
        .data(data)
    );

    initial begin
        #1;
        address = 26'h0000000;
        #1;
        if (data !== 32'hE27F_E37F)
            $fatal(1, "reset code word mismatch: %h", data);

        // Stable boot configuration signature block at 0x7E0..0x7EC.
        address = 26'h00007E0;
        #1;
        if (data !== 32'h00000008)
            $fatal(1, "BCR1 signature mismatch: %h", data);
        address = 26'h00007E4;
        #1;
        if (data !== 32'h00003FF0)
            $fatal(1, "BCR2 signature mismatch: %h", data);
        address = 26'h00007E8;
        #1;
        if (data !== 32'h0000563C)
            $fatal(1, "MCR signature mismatch: %h", data);
        address = 26'h00007EC;
        #1;
        if (data !== 32'h0000A53E)
            $fatal(1, "RTCOR signature mismatch: %h", data);

        // Sparse ROM zero-fill: unlisted zero-valued literal words must read as zero.
        address = 26'h00007D0;
        #1;
        if (data !== 32'h00000000)
            $fatal(1, "sparse ROM zero-fill mismatch: %h", data);

        // 0x7F0 remains the SDRAM-success handoff observed by the board.
        // It now branches into the second-stage loader immediately after 0x800.
        address = 26'h00007F0;
        #1;
        if (data === 32'h0000_0000 || data === 32'hAFFE_0009)
            $fatal(1, "SDRAM handoff instruction missing at 0x7F0: %h", data);

        address = 26'h00007F8;
        #1;
        if (data !== 32'hAFFE_0009)
            $fatal(1, "FAIL marker mismatch at 0x7F8: %h", data);

        address = 26'h0000800;
        #1;
        if (data === 32'h0000_0000)
            $fatal(1, "second-stage loader entry is empty at 0x800");

        $display("PASS: generated SH7709 boot ROM instruction and status words");
        $finish;
    end
endmodule
