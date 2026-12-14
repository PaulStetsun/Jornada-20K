`timescale 1ns/1ps
module tb_jornada_companion_keyboard;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset = 1'b1;
    reg data_strobe = 1'b0;
    reg data_start = 1'b0;
    reg [7:0] data_in = 8'h00;
    reg [7:0] ptd_o = 8'hFF;
    reg [7:0] ptd_oe = 8'h00;
    reg [7:0] pte_o = 8'hFF;
    reg [7:0] pte_oe = 8'h00;

    wire [7:0] ptc_i, ptf_i;
    wire key_activity;
    integer activity_count = 0;

    always @(posedge clk) begin
        if (key_activity) activity_count <= activity_count + 1;
    end

    jornada_companion_keyboard dut (
        .clk(clk), .reset(reset),
        .data_strobe(data_strobe), .data_start(data_start), .data_in(data_in),
        .ptd_o(ptd_o), .ptd_oe(ptd_oe),
        .pte_o(pte_o), .pte_oe(pte_oe),
        .ptc_i(ptc_i), .ptf_i(ptf_i),
        .key_activity(key_activity)
    );

    task companion_byte;
        input start;
        input [7:0] value;
        begin
            @(negedge clk);
            data_strobe = 1'b1;
            data_start = start;
            data_in = value;
            @(negedge clk);
            data_strobe = 1'b0;
            data_start = 1'b0;
        end
    endtask

    task select_col4;
        begin
            ptd_oe = 8'h00;
            pte_oe = 8'h02;
            pte_o = 8'hFD;
            repeat (2) @(posedge clk);
        end
    endtask

    task select_col1;
        begin
            ptd_oe = 8'h20;
            ptd_o = 8'hDF;
            pte_oe = 8'h00;
            repeat (2) @(posedge clk);
        end
    endtask

    initial begin
        repeat (5) @(posedge clk);
        reset = 1'b0;
        repeat (3) @(posedge clk);

        // Companion HID target, command 1, A make (usage 0x04).
        companion_byte(1'b1, 8'd1);
        companion_byte(1'b0, 8'h04);
        select_col4();
        if (ptc_i[4] !== 1'b0)
            $fatal(1, "Companion HID A make did not close matrix row 4");
        // B make in column 1, then both held keys must remain independently.
        companion_byte(1'b0, 8'h05);
        select_col1();
        if (ptf_i[6] !== 1'b0)
            $fatal(1, "Companion HID B make did not close matrix row 14");
        select_col4();
        if (ptc_i[4] !== 1'b0)
            $fatal(1, "A was lost while selecting B's matrix column");

        // Release A only; B must remain pressed.
        companion_byte(1'b0, 8'h84);
        select_col4();
        if (ptc_i[4] !== 1'b1)
            $fatal(1, "Companion HID A release did not open matrix row");
        select_col1();
        if (ptf_i[6] !== 1'b0)
            $fatal(1, "Releasing A incorrectly released B");

        companion_byte(1'b0, 8'h85);
        select_col1();
        if (ptf_i[6] !== 1'b1)
            $fatal(1, "Companion HID B release did not open matrix row");

        // Keypad 5 and Left Ctrl cover a non-letter and modifier path.
        companion_byte(1'b0, 8'h5D); // HID keypad 5 -> Set-2 73
        ptd_oe = 8'h02;
        ptd_o = 8'hFD; // column 0
        repeat (2) @(posedge clk);
        if (ptc_i[5] !== 1'b0)
            $fatal(1, "Companion HID keypad 5 matrix mapping failed");
        companion_byte(1'b0, 8'hE8); // release HID modifier alias Left Ctrl
        companion_byte(1'b0, 8'h68); // press Left Ctrl
        ptd_o = 8'hFD;
        repeat (2) @(posedge clk);
        if (ptc_i[2] !== 1'b0)
            $fatal(1, "Companion modifier mapping to Left Ctrl failed");

        if (activity_count < 6)
            $fatal(1, "Companion keyboard activity counter missed key transitions");

        $display("PASS: FPGA Companion HID keyboard -> Jornada 8x16 matrix");
        $finish;
    end

    initial begin
        #1_000_000;
        $fatal(1, "timeout waiting for Companion keyboard test");
    end
endmodule
