`timescale 1ns/1ps
module tb_jornada_smoke;
  reg clk=0, reset=1;
  always #5 clk=~clk;

  wire [9:0] x,y;
  wire active,hsync,vsync,panel_active;
  wire [9:0] panel_x;
  wire [8:0] panel_y;

  jornada_vga_timing timing(
    .clk_pixel(clk),.reset(reset),.x(x),.y(y),
    .active(active),.hsync(hsync),.vsync(vsync),
    .panel_active(panel_active),.panel_x(panel_x),.panel_y(panel_y)
  );

  reg strobe=0,start=0;
  reg [7:0] data=0;
  wire event_strobe;
  wire [2:0] buttons;
  wire signed [8:0] dx,dy;
  jornada_companion_mouse mouse(
    .clk(clk),.reset(reset),.data_strobe(strobe),.data_start(start),
    .data_in(data),.event_strobe(event_strobe),.buttons(buttons),.dx(dx),.dy(dy)
  );

  wire [9:0] pen_x;
  wire [7:0] pen_y;
  wire pen_down;
  jornada_mouse_touch touch(
    .clk(clk),.reset(reset),.event_strobe(event_strobe),
    .buttons(buttons),.dx(dx),.dy(dy),.pen_x(pen_x),.pen_y(pen_y),
    .pen_down(pen_down)
  );

  task send_byte(input reg is_start,input reg [7:0] value);
    begin
      @(negedge clk); start=is_start; data=value; strobe=1;
      @(negedge clk); strobe=0; start=0;
    end
  endtask

  initial begin
    repeat(4) @(negedge clk); reset=0;
    // Companion HID mouse command 2, left button, +5 X, +3 Y.
    send_byte(1,8'd2);
    send_byte(0,8'b00000001);
    send_byte(0,8'd5);
    send_byte(0,8'd3);
    repeat(4) @(negedge clk);
    if (pen_x !== 10'd325 || pen_y !== 8'd123 || !pen_down)
      $fatal(1,"mouse/touch test failed x=%0d y=%0d down=%b",pen_x,pen_y,pen_down);
    $display("PASS: Companion mouse packet -> Jornada pen coordinates");
    $finish;
  end
endmodule
