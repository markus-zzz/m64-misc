`default_nettype none

module core_top(
  input wire clk_sys,
  input wire clk_pixel,
  input wire clk_audio,
  input wire rst, // clk_sys domain
  // MCU/SPI bus interface (clk_sys)
  input wire   [31:0] bus_addr,
  input wire   [31:0] bus_wdata,
  input wire          bus_wen,
  output logic [31:0] bus_rdata,
  input wire          bus_ren,
  // PSRAM #0 Burst interface (clk_sys)
  output logic [31:0] psram0_burst_addr,
  output logic  [7:0] psram0_burst_len,
  output logic [31:0] psram0_burst_wdata,
  input  wire  [31:0] psram0_burst_rdata,
  output logic        psram0_burst_req,
  output logic        psram0_burst_wen, // XXX: Or shoudl be rreq wreq?
  input  wire         psram0_burst_ack,
  // PSRAM #1 Burst interface (clk_sys)
  output logic [31:0] psram1_burst_addr,
  output logic  [7:0] psram1_burst_len,
  output logic [31:0] psram1_burst_wdata,
  input  wire  [31:0] psram1_burst_rdata,
  output logic        psram1_burst_req,
  output logic        psram1_burst_wen, // XXX: Or shoudl be rreq wreq?
  input  wire         psram1_burst_ack,
  // PSRAM #2 Burst interface (clk_sys)
  output logic [31:0] psram2_burst_addr,
  output logic  [7:0] psram2_burst_len,
  output logic [31:0] psram2_burst_wdata,
  input  wire  [31:0] psram2_burst_rdata,
  output logic        psram2_burst_req,
  output logic        psram2_burst_wen, // XXX: Or shoudl be rreq wreq?
  input  wire         psram2_burst_ack,
  // Joybus controllers (clk_sys)
  input wire   [31:0] joybus0_ctrlr,
  input wire   [31:0] joybus1_ctrlr,
  input wire   [31:0] joybus2_ctrlr,
  input wire   [31:0] joybus3_ctrlr,
  // Video interface (clk_pixel)
  input wire   [11:0] cx,
  input wire   [10:0] cy,
  input wire          vsync,
  input wire          hsync,
  output logic [23:0] rgb,
  // Audio interface (clk_audio)
  output logic [15:0] audio_left,
  output logic [15:0] audio_right
);

  assign psram0_burst_addr = 32'h0;
  assign psram0_burst_len  = 8'h0;
  assign psram0_burst_wdata = 32'h0;
  assign psram0_burst_req = 1'b0;
  assign psram0_burst_wen = 1'b0;

  assign psram1_burst_addr = 32'h0;
  assign psram1_burst_len  = 8'h0;
  assign psram1_burst_wdata = 32'h0;
  assign psram1_burst_req = 1'b0;
  assign psram1_burst_wen = 1'b0;

  assign psram2_burst_addr = 32'h0;
  assign psram2_burst_len  = 8'h0;
  assign psram2_burst_wdata = 32'h0;
  assign psram2_burst_req = 1'b0;
  assign psram2_burst_wen = 1'b0;

  logic vsync_rise;
  synch synch_vsync(.i(vsync), .clk(clk_sys), .rise(vsync_rise));

  //
  // Sprite image
  //

  logic [10:0] image_pos_x;
  logic [10:0] image_pos_y;

  always_ff @(posedge clk_sys) begin
    if (rst) begin
      image_pos_x <= 0;
      image_pos_y <= 0;
    end else if (vsync_rise) begin
      image_pos_x <= $signed(image_pos_x) + ($signed(joybus0_ctrlr[15:8]) >>> 4);
      image_pos_y <= $signed(image_pos_y) - ($signed(joybus0_ctrlr[7:0]) >>> 4);
    end
  end

  logic [23:0] rgb_array [0:128*128-1];
  logic [13:0] rgb_array_idx;
  logic [6:0] rgb_idx_h;
  logic [6:0] rgb_idx_v;
  logic [23:0] rgb_data;
  assign rgb_idx_v = image_pos_y - cy;
  assign rgb_idx_h = image_pos_x - cx;
  assign rgb_data = rgb_array[rgb_array_idx];

  always_ff @(posedge clk_sys) begin
    if (bus_wen && (bus_addr[31:28] == 4'h4))
      rgb_array[bus_addr[31:2]] <= bus_wdata;
  end

  always_ff @(posedge clk_pixel) begin
    rgb_array_idx <= {rgb_idx_v, rgb_idx_h};
    rgb <= 24'h0;
    if ((cy > image_pos_y) && (cy <= image_pos_y + 128) && (cx > image_pos_x) && (cx <= image_pos_x + 128)) begin
      rgb <= rgb_data; // Draw image
    end
    else begin
      rgb <= (cx[6:0] == 0) || (cy[6:0] == 0) ? 24'hffffff : 24'h0;
    end
  end

  //
  // Audio sample
  //

  logic [15:0] audio_array [0:16'hffff];
  logic [15:0] audio_idx;

  always_ff @(posedge clk_sys) begin
    if (bus_wen && (bus_addr[31:28] == 4'h5))
      audio_array[bus_addr[31:2]] <= bus_wdata;
  end

  logic [31:0] joybus_ctrlr_audio[3];
  always_ff @(posedge clk_audio) begin
    joybus_ctrlr_audio[0] <= joybus0_ctrlr;
    joybus_ctrlr_audio[1] <= joybus_ctrlr_audio[0];
    joybus_ctrlr_audio[2] <= joybus_ctrlr_audio[1];

    audio_left <= audio_array[audio_idx];
    audio_right <= audio_array[audio_idx];

    if ((joybus_ctrlr_audio[1] & ~joybus_ctrlr_audio[2]) & (1 << 29)) audio_idx <= 0;
    else if (audio_idx != 16'hffff) audio_idx <= audio_idx + 1;
  end

endmodule
