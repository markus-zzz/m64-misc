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

  logic hsync_fall, vsync_rise;
  synch synch_hsync(.i(hsync), .clk(clk_pixel), .fall(hsync_fall));
  synch synch_vsync(.i(vsync), .clk(clk_pixel), .rise(vsync_rise));

  //
  // Input Image
  //
  logic in_sof, in_eol, in_req, in_valid;
  logic [23:0] rgb_array [0:320*200-1];
  logic [15:0] rgb_array_idx, rbg_array_idx_base;
  logic [23:0] rgb_data;
  assign rgb_data = rgb_array[rgb_array_idx];

  initial begin
    $readmemh("/home/markus/work/repos/m64-misc/fpga/cores/scaler/image.mem", rgb_array);
  end

  always_ff @(posedge clk_pixel) begin
    if (rst | in_sof) begin
      rbg_array_idx_base <= 0;
      rgb_array_idx <= 0;
    end else if (in_eol) begin
      rbg_array_idx_base <= rbg_array_idx_base + 320;
      rgb_array_idx <= rbg_array_idx_base + 320;
    end else if (in_req) begin
      rgb_array_idx <= rgb_array_idx + 1;
    end
  end

  always_ff @(posedge clk_sys) begin
    if (bus_wen && (bus_addr[31:28] == 4'h4))
      rgb_array[bus_addr[31:2]] <= bus_wdata;
  end

  always_ff @(posedge clk_pixel) in_valid <= in_req;

  //
  // Video Scaler
  //
  video_scaler #(
    .HCOEFFS_INIT_MEM("/home/markus/work/repos/m64-misc/fpga/cores/scaler/coeffs.mem"),
    .VCOEFFS_INIT_MEM("/home/markus/work/repos/m64-misc/fpga/cores/scaler/coeffs.mem")
  )scaler(
    .clk_sys(clk_sys),
    .clk_pixel(clk_pixel),
    .rst(rst),
    // Bus interface (MCU/SPI)
    .bus_addr(bus_addr),
    .bus_wdata(bus_wdata),
    .bus_wen(bus_wen),
    // Input video frame
    .in_req(in_req),
    .in_valid(in_valid),
    .in_sof(in_sof),
    .in_eol(in_eol),
    .in_r(rgb_data[23:16]),
    .in_g(rgb_data[15:8]),
    .in_b(rgb_data[7:0]),
    // Output video frame
    .out_sof(cx == 0 && cy == 0),
    .out_eol(cx == 0),
    .out_r(rgb[23:16]),
    .out_g(rgb[15:8]),
    .out_b(rgb[7:0])
  );

endmodule
