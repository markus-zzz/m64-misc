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

  reg [31:0] state;
  reg [31:0] next_state;
  integer i;

  // Unroll 8 shifts of a 32-bit Galois LFSR in one clock cycle
  // Polynomial: x^32 + x^22 + x^2 + x + 1 -> mask 32'h80200003
  always_comb begin
    next_state = state;
    for (i = 0; i < 8; i = i + 1) begin
      if (next_state[0])
        next_state = (next_state >> 1) ^ 32'h80200003;
      else
        next_state = (next_state >> 1);
    end
  end

  always_ff @(posedge clk_pixel or posedge rst) begin
    if (rst) state <= 32'hACE1_1234; // Any non-zero seed
    else state <= next_state;
  end

  // Take the 8 bits shifted out during this cycle
  assign rgb = {3{state[7:0]}};

endmodule
