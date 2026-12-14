`timescale 1ns/1ps

module tb_sh7709s_mmu;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset_n = 1'b0;
    reg reg_write = 1'b0;
    reg reg_read = 1'b0;
    reg [31:0] reg_addr = 32'd0;
    reg [31:0] reg_wdata = 32'd0;
    wire [31:0] reg_rdata;
    reg ldtlb = 1'b0;

    reg access_valid = 1'b0;
    reg access_commit = 1'b0;
    reg [31:0] access_vaddr = 32'd0;
    reg access_write = 1'b0;
    reg user_mode = 1'b0;
    wire [31:0] physical_addr;
    wire cacheable;
    wire translated;
    wire fault_valid;
    wire [2:0] fault_class;
    wire [11:0] fault_expevt;
    wire [31:0] fault_vector;
    wire [1:0] fault_way;

    localparam [31:0] MMUCR = 32'hFFFF_FFE0;
    localparam [31:0] PTEH  = 32'hFFFF_FFF0;
    localparam [31:0] PTEL  = 32'hFFFF_FFF4;
    localparam [31:0] TTB   = 32'hFFFF_FFF8;
    localparam [31:0] TEA   = 32'hFFFF_FFFC;

    localparam [2:0] FC_NONE=0, FC_MISS=1, FC_INVALID=2,
                     FC_PROTECT=3, FC_PAGEWR=4, FC_ADDRESS=5;

    sh7709s_mmu dut (
        .clk(clk), .reset_n(reset_n),
        .reg_write(reg_write), .reg_read(reg_read),
        .reg_addr(reg_addr), .reg_wdata(reg_wdata),
        .reg_rdata(reg_rdata), .ldtlb(ldtlb),
        .access_valid(access_valid), .access_commit(access_commit), .access_vaddr(access_vaddr),
        .access_write(access_write), .user_mode(user_mode),
        .physical_addr(physical_addr), .cacheable(cacheable),
        .translated(translated), .fault_valid(fault_valid),
        .fault_class(fault_class), .fault_expevt(fault_expevt),
        .fault_vector(fault_vector), .fault_way(fault_way)
    );

    task write_reg;
        input [31:0] address;
        input [31:0] value;
        begin
            @(negedge clk);
            reg_addr = address;
            reg_wdata = value;
            reg_write = 1'b1;
            @(posedge clk);
            #1;
            reg_write = 1'b0;
        end
    endtask

    task load_entry;
        input [31:0] vaddr;
        input [7:0] asid;
        input [31:0] pte_low;
        input [1:0] way;
        input ix_mode;
        input sv_mode;
        reg [31:0] mmucr_value;
        begin
            write_reg(PTEH, {vaddr[31:10], 2'b00, asid});
            write_reg(PTEL, pte_low);
            mmucr_value = 32'h0000_0001 | (way << 4);
            if (ix_mode) mmucr_value = mmucr_value | 32'h0000_0002;
            if (sv_mode) mmucr_value = mmucr_value | 32'h0000_0100;
            write_reg(MMUCR, mmucr_value);
            @(negedge clk);
            ldtlb = 1'b1;
            @(posedge clk);
            #1;
            ldtlb = 1'b0;
        end
    endtask

    task check_access;
        input [31:0] vaddr;
        input wr;
        input user;
        input [2:0] expected_class;
        input [11:0] expected_event;
        input [31:0] expected_pa;
        input expected_cacheable;
        input [31:0] expected_vector;
        begin
            @(negedge clk);
            access_vaddr = vaddr;
            access_write = wr;
            user_mode = user;
            access_valid = 1'b1;
            access_commit = 1'b1;
            #1;
            if (fault_class !== expected_class)
                $fatal(1, "class mismatch VA=%h got=%0d expected=%0d",
                       vaddr, fault_class, expected_class);
            if (fault_expevt !== expected_event)
                $fatal(1, "EXPEVT mismatch VA=%h got=%h expected=%h",
                       vaddr, fault_expevt, expected_event);
            if (fault_vector !== expected_vector)
                $fatal(1, "vector mismatch VA=%h got=%h expected=%h",
                       vaddr, fault_vector, expected_vector);
            if (!fault_valid && (physical_addr !== expected_pa))
                $fatal(1, "PA mismatch VA=%h got=%h expected=%h",
                       vaddr, physical_addr, expected_pa);
            if (!fault_valid && (cacheable !== expected_cacheable))
                $fatal(1, "C-bit mismatch VA=%h got=%b expected=%b",
                       vaddr, cacheable, expected_cacheable);
            @(posedge clk);
            @(negedge clk);
            access_valid = 1'b0;
            access_commit = 1'b0;
        end
    endtask

    reg [31:0] va4k;
    reg [31:0] va1k;
    reg [31:0] pte;
    reg [31:0] expected_pa;

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk);
        reset_n = 1'b1;

        // With AT=0, P1/P2 aliases map into the 29-bit physical window.
        check_access(32'hA000_1234, 1'b0, 1'b0,
                     FC_NONE, 12'h000, 32'h0000_1234, 1'b0, 32'h0000_0100);

        // P1 is direct and cacheable. P2 is direct and non-cacheable.
        write_reg(MMUCR, 32'h0000_0001);
        check_access(32'h8000_1234, 1'b0, 1'b0,
                     FC_NONE, 12'h000, 32'h0000_1234, 1'b1, 32'h0000_0100);
        check_access(32'hA000_2345, 1'b0, 1'b0,
                     FC_NONE, 12'h000, 32'h0000_2345, 1'b0, 32'h0000_0100);

        // P4 stays in the full register address space.
        check_access(32'hFFFF_FFF0, 1'b0, 1'b0,
                     FC_NONE, 12'h000, 32'hFFFF_FFF0, 1'b0, 32'h0000_0100);

        // 4 KiB page: verify translation, C-bit, and write access.
        va4k = 32'h1234_5678;
        pte = 32'h0000_0000;
        pte[28:10] = 19'h12345;
        pte[8] = 1'b1;       // V
        pte[6:5] = 2'b11;    // privileged/user read-write
        pte[4] = 1'b1;       // 4 KiB
        pte[3] = 1'b1;       // cacheable
        pte[2] = 1'b1;       // dirty
        pte[1] = 1'b0;       // not shared: ASID match required
        load_entry(va4k, 8'h5A, pte, 2'd0, 1'b0, 1'b0);

        expected_pa = ((32'h12345 >> 2) << 12) | (va4k & 32'h0000_0FFF);
        check_access(va4k, 1'b0, 1'b0, FC_NONE, 12'h000,
                     expected_pa, 1'b1, 32'h0000_0100);
        check_access(va4k + 32'd4, 1'b1, 1'b1, FC_NONE, 12'h000,
                     expected_pa + 32'd4, 1'b1, 32'h0000_0100);

        // A different ASID must miss when SH=0 and IX=0.
        write_reg(PTEH, {va4k[31:10], 2'b00, 8'h5B});
        check_access(va4k, 1'b0, 1'b0, FC_MISS, 12'h040,
                     32'd0, 1'b0, 32'h0000_0400);

        // TLB invalid is a tag hit with V=0; vector differs from a TLB miss.
        va1k = 32'h2345_6ABC;
        pte = 32'h0000_0000;
        pte[28:10] = 19'h23456;
        pte[8] = 1'b0;
        pte[6:5] = 2'b11;
        pte[4] = 1'b0;       // 1 KiB
        pte[3] = 1'b1;
        pte[2] = 1'b1;
        load_entry(va1k, 8'h21, pte, 2'd1, 1'b0, 1'b0);
        check_access(va1k, 1'b0, 1'b0, FC_INVALID, 12'h040,
                     32'd0, 1'b0, 32'h0000_0100);

        // 1 KiB page: PPN[11:10] are retained, and only VA[9:0] is offset.
        pte[8] = 1'b1;
        load_entry(va1k, 8'h21, pte, 2'd1, 1'b0, 1'b0);
        expected_pa = (32'h23456 << 10) | (va1k & 32'h0000_03FF);
        check_access(va1k, 1'b0, 1'b0, FC_NONE, 12'h000,
                     expected_pa, 1'b1, 32'h0000_0100);

        // Initial page write is independent of PR permissions.
        pte[2] = 1'b0;
        load_entry(va1k, 8'h21, pte, 2'd1, 1'b0, 1'b0);
        check_access(va1k, 1'b1, 1'b0, FC_PAGEWR, 12'h080,
                     32'd0, 1'b0, 32'h0000_0100);

        // PR=10 allows user reads but rejects user writes.
        pte[2] = 1'b1;
        pte[6:5] = 2'b10;
        load_entry(va1k, 8'h21, pte, 2'd1, 1'b0, 1'b0);
        check_access(va1k, 1'b0, 1'b1, FC_NONE, 12'h000,
                     expected_pa, 1'b1, 32'h0000_0100);
        check_access(va1k, 1'b1, 1'b1, FC_PROTECT, 12'h0C0,
                     32'd0, 1'b0, 32'h0000_0100);

        // PTEH/TTB/TEA and MMUCR are readable from their P4 register window.
        reg_read = 1'b1;
        reg_addr = PTEH;
        #1;
        if (reg_rdata[7:0] !== 8'h21)
            $fatal(1, "PTEH ASID readback failed: %h", reg_rdata);
        reg_addr = TTB;
        #1;
        if (reg_rdata !== 32'd0)
            $fatal(1, "TTB reset/readback failed: %h", reg_rdata);
        reg_addr = MMUCR;
        #1;
        if (reg_rdata[0] !== 1'b1 || reg_rdata[5:4] !== 2'd1)
            $fatal(1, "MMUCR readback failed: %h", reg_rdata);
        reg_read = 1'b0;

        $display("PASS: SH7709S MMU/TLB translation, bypass, protection, exceptions");
        $finish;
    end
endmodule
