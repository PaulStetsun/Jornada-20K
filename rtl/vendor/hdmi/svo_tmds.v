/*
 *  SVO - Simple Video Out FPGA Core
 *
 *  Copyright (C) 2014  Clifford Wolf <clifford@clifford.at>
 *  
 *  Permission to use, copy, modify, and/or distribute this software for any
 *  purpose with or without fee is hereby granted, provided that the above
 *  copyright notice and this permission notice appear in all copies.
 *  
 *  THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
 *  WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
 *  MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
 *  ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
 *  WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
 *  ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
 *  OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
 *
 */

`timescale 1ns / 1ps
`include "svo_defines.vh"

module svo_tmds (
	input clk, resetn, de,
	input [1:0] ctrl,
	input [7:0] din,
	output reg [9:0] dout
);


	// Variable and function names below match the spec names for
	// better readability when comparing to spec encoder flow diagram.
	wire [7:0] D = din;

	function [3:0] N1;
		// Count the number of '1' bits.
		input [7:0] bits;
		integer i;
		begin
			N1 = 0;
			for (i = 0; i < 8; i = i+1)
				N1 = N1 + bits[i];
		end
	endfunction

	function [3:0] N0;
		// Count the number of '0' bits.
		input [7:0] bits;
		integer i;
		begin
			N0 = 0;
			for (i = 0; i < 8; i = i+1)
				N0 = N0 + !bits[i];
		end
	endfunction

	reg [9:0] q_out, q_out_next;
	reg [3:0] N0_q_m_comb, N1_q_m_comb;
	reg [8:0] q_m_comb;

	// Stage 1 registers (splits 20-level combinational path into 2 fast 74.25 MHz stages)
	reg        de_s1;
	reg [1:0]  ctrl_s1;
	reg [8:0]  q_m_s1;
	reg [3:0]  N0_q_m_s1, N1_q_m_s1;

	reg signed [7:0] cnt, cnt_next, cnt_tmp;

	always @* begin
		if ((N1(D) > 4) | ((N1(D) == 4) & (D[0] == 0))) begin
			q_m_comb[0] =              D[0];
			q_m_comb[1] = q_m_comb[0] ^~ D[1];
			q_m_comb[2] = q_m_comb[1] ^~ D[2];
			q_m_comb[3] = q_m_comb[2] ^~ D[3];
			q_m_comb[4] = q_m_comb[3] ^~ D[4];
			q_m_comb[5] = q_m_comb[4] ^~ D[5];
			q_m_comb[6] = q_m_comb[5] ^~ D[6];
			q_m_comb[7] = q_m_comb[6] ^~ D[7];
			q_m_comb[8] = 1'b0;
		end else begin
			q_m_comb[0] =             D[0];
			q_m_comb[1] = q_m_comb[0] ^ D[1];
			q_m_comb[2] = q_m_comb[1] ^ D[2];
			q_m_comb[3] = q_m_comb[2] ^ D[3];
			q_m_comb[4] = q_m_comb[3] ^ D[4];
			q_m_comb[5] = q_m_comb[4] ^ D[5];
			q_m_comb[6] = q_m_comb[5] ^ D[6];
			q_m_comb[7] = q_m_comb[6] ^ D[7];
			q_m_comb[8] = 1'b1;
		end
		N0_q_m_comb = N0(q_m_comb[7:0]);
		N1_q_m_comb = N1(q_m_comb[7:0]);
	end

	always @(posedge clk) begin
		if (!resetn) begin
			de_s1     <= 1'b0;
			ctrl_s1   <= 2'b00;
			q_m_s1    <= 9'd0;
			N0_q_m_s1 <= 4'd0;
			N1_q_m_s1 <= 4'd0;
			cnt       <= 0;
			q_out     <= 0;
			dout      <= 0;
		end else begin
			// Stage 1 capture
			de_s1     <= de;
			ctrl_s1   <= ctrl;
			q_m_s1    <= q_m_comb;
			N0_q_m_s1 <= N0_q_m_comb;
			N1_q_m_s1 <= N1_q_m_comb;

			// Stage 2: DC balance & disparity
			if (!de_s1) begin
				cnt <= 0;
				case (ctrl_s1)
					2'b00: q_out <= 10'b1101010100;
					2'b01: q_out <= 10'b0010101011;
					2'b10: q_out <= 10'b0101010100;
					2'b11: q_out <= 10'b1010101011;
				endcase
			end else begin
				if ((cnt == 0) | (N1_q_m_s1 == N0_q_m_s1)) begin
					q_out_next[9]   = ~q_m_s1[8];
					q_out_next[8]   =  q_m_s1[8];
					q_out_next[7:0] = (q_m_s1[8] ? q_m_s1[7:0] : ~q_m_s1[7:0]);
					if (q_m_s1[8] == 0) begin
						cnt_next = cnt + (N0_q_m_s1 - N1_q_m_s1);
					end else begin
						cnt_next = cnt + (N1_q_m_s1 - N0_q_m_s1);
					end
				end else if (((cnt > 0) & (N1_q_m_s1 > N0_q_m_s1)) | (((cnt < 0) & (N0_q_m_s1 > N1_q_m_s1)))) begin
					q_out_next[9]   =  1'b1;
					q_out_next[8]   =  q_m_s1[8];
					q_out_next[7:0] = ~q_m_s1[7:0];
					cnt_tmp         = cnt + (N0_q_m_s1 - N1_q_m_s1);
					if (q_m_s1[8]) begin
						cnt_next = cnt_tmp + 2'h2;
					end else begin
						cnt_next = cnt_tmp;
					end
				end else begin
					q_out_next[9]   =  1'b0;
					q_out_next[8]   =  q_m_s1[8];
					q_out_next[7:0] =  q_m_s1[7:0];
					cnt_tmp         = cnt + (N1_q_m_s1 - N0_q_m_s1);
					if (q_m_s1[8]) begin
						cnt_next = cnt_tmp;
					end else begin
						cnt_next = cnt_tmp - 2'h2;
					end
				end
				cnt   <= cnt_next;
				q_out <= q_out_next;
			end

			dout <= q_out;
		end
	end
endmodule
