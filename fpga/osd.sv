`default_nettype none

//
// On Screen Display (OSD) Overlay 64x32
//
module on_screen_display(
  input wire clk_sys,
  input wire clk_pixel,
  // Pixel domain
  input wire   [11:0] cx,
  input wire   [10:0] cy,
  input wire   [23:0] rgb_in,
  output logic [23:0] rgb_out,
  // System domain bus interface
  input wire [31:0] bus_addr,
  input wire [31:0] bus_wdata,
  input wire        bus_wen,
  // System domain OSD controll register still set outside
  input wire [31:0] osd_ctrl
);

  localparam integer RES_X = 1920;
  localparam integer RES_Y = 1080;
  localparam integer OSD_W = 64*16;
  localparam integer OSD_H = 32*16;

  localparam integer BAR_WEST  = RES_X/2-OSD_W/2;
  localparam integer BAR_EAST  = RES_X/2+OSD_W/2;
  localparam integer BAR_NORTH = RES_Y/2-OSD_H/2;
  localparam integer BAR_SOUTH = RES_Y/2+OSD_H/2;

  logic [14:0] screen_pos, screen_pos_plus_one, screen_pos_prev;
  logic screen_pos_inc;
  logic [3:0] row;
  logic osd_v_active, osd_h_active;
  logic osd_active, osd_pixel;

  assign osd_active = osd_ctrl[0] & osd_v_active & osd_h_active;
  assign screen_pos_plus_one = screen_pos + 1;

  always @(posedge clk_pixel) begin
    if (osd_active) screen_pos <= screen_pos_plus_one;

    if (cx == BAR_WEST) begin
      osd_h_active <= 1;
    end else if (cx == BAR_EAST) begin
      if (row == 15)  screen_pos_prev <= screen_pos_plus_one;
      else screen_pos <= screen_pos_prev;
      osd_h_active <= 0;
      row <= row + 1;
    end

    if (cy == BAR_NORTH) begin
      row <= 0;
      osd_v_active <= 1;
      screen_pos <= 0;
      screen_pos_prev <= 0;
    end else if (cy == BAR_SOUTH) begin
      osd_v_active <= 0;
    end
  end

  // Screen RAM 64x32x8 (2KB)
  logic [31:0] screen_dword;
  logic [7:0] screen_char;
  logic [1:0] screen_char_idx;
  always_ff @(posedge clk_pixel) screen_char_idx <= screen_pos[5:4];
  assign screen_char = screen_dword[(3-screen_char_idx)*8+:8];
  dpram #(
    .ADDR_WIDTH(9),
    .DATA_WIDTH(32)
  ) u_osd_screen_ram (
    .rd_clk(clk_pixel),
    .rd_addr(screen_pos[14:6]),
    .rd_data(screen_dword),
    .wr_clk(clk_sys),
    .wr_addr(bus_addr[31:2]),
    .wr_data(bus_wdata),
    .wr_en(bus_wen && (bus_addr[31:16] == 16'h1002))
  );
  // Character Set RAM 128x16x16 (4KB)
  logic [31:0] char_dword;
  logic [15:0] char;
  assign char = char_dword[row[0]*16+:16];
  dpram #(
    .ADDR_WIDTH(10),
    .DATA_WIDTH(32)
  ) u_osd_charset_ram (
    .rd_clk(clk_pixel),
    .rd_addr({screen_char[6:0], row[3:1]}),
    .rd_data(char_dword),
    .wr_clk(clk_sys),
    .wr_addr(bus_addr[31:2]),
    .wr_data(bus_wdata),
    .wr_en(bus_wen && (bus_addr[31:16] == 16'h1003))
  );

  logic [15:0] char_shift;
  always_ff @(posedge clk_pixel) begin
    if (screen_pos[3:0] == 4'h5) char_shift <= screen_char[7] ? ~char : char;
    else char_shift <= {char_shift[14:0], 1'b0};
  end

  always_ff @(posedge clk_pixel) osd_pixel <= osd_active & char_shift[15];

  always_ff @(posedge clk_pixel) begin
    rgb_out <= rgb_in;
    if (osd_active) begin
      rgb_out <= {2'h0, rgb_in[23:18], 2'h0, rgb_in[15:10], 2'h0, rgb_in[7:2]};
      if (osd_pixel) rgb_out <= 24'hffffff;
    end
  end

endmodule
