/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off PINMISSING */
/* verilator lint_off DECLFILENAME */

module dot_clamp(
  input wire clk,
  input wire [7:0] x0,
  input wire [7:0] x1,
  input wire [7:0] x2,
  input wire [7:0] x3,
  input wire [9:0] h0,
  input wire [9:0] h1,
  input wire [9:0] h2,
  input wire [9:0] h3,
  output logic [7:0] y
);
  logic signed [17:0] prod_0, prod_1, prod_2, prod_3;
  logic signed [18:0] sum_0, sum_1;
  logic signed [19:0] sum;
  assign sum = sum_0 + sum_1;
  always_ff @(posedge clk) begin
    prod_0 <= $signed({1'b0, x0}) * $signed(h0);
    prod_1 <= $signed({1'b0, x1}) * $signed(h1);
    prod_2 <= $signed({1'b0, x2}) * $signed(h2);
    prod_3 <= $signed({1'b0, x3}) * $signed(h3);
    sum_0 <= prod_0 + prod_1;
    sum_1 <= prod_2 + prod_3;

    // Clamp 0..255
    if (sum < 0 ) y <= 0;
    else if (sum > 20'hffff) y <= 8'd255;
    else y <= sum[15:8];
  end
endmodule

module video_scaler #(
  parameter INPUT_WIDTH_PX = 320,
  parameter INPUT_HEIGHT_PX = 200,
  parameter OUTPUT_WIDTH_PX = 1920,
  parameter OUTPUT_HEIGHT_PX = 1080,
  parameter PHASE_BITS = 6,
  parameter PHASE_SUB_BITS = 4,
  parameter COEFF_BITS = 10,
  parameter HCOEFFS_INIT_MEM = "",
  parameter VCOEFFS_INIT_MEM = ""
)(
  input wire clk_sys,
  input wire clk_pixel,
  input wire rst, // clk_sys domain
  // MCU/SPI bus interface (clk_sys)
  input wire   [31:0] bus_addr,
  input wire   [31:0] bus_wdata,
  input wire          bus_wen,
  // Input video frame
  output logic        in_req,
  input   wire        in_valid,
  output logic        in_sof,
  output logic        in_eol,
  input   wire [7:0]  in_r,
  input   wire [7:0]  in_g,
  input   wire [7:0]  in_b,
  // Output video frame
  input   wire        out_sof,
  input   wire        out_eol,
  output logic [7:0]  out_r,
  output logic [7:0]  out_g,
  output logic [7:0]  out_b
);
  typedef struct packed {
    logic [7:0] r, g, b;
  } rgb_t;

  rgb_t in_rgb, hout_rgb, vout_rgb;
  assign in_rgb = {in_r, in_g, in_b};
  assign {out_r, out_g, out_b} = vout_rgb;

  logic [31:0] bus_wdata_prev;
  always_ff @(posedge clk_sys) begin
    if (bus_wen) bus_wdata_prev <= bus_wdata;
  end

  assign in_sof = out_sof;

  //
  // Horizontal upscaling
  //

  rgb_t hx_m1, hx_p0, hx_p1, hx_p2;

  // Note that hphase_acc has a wrap bit
  logic [PHASE_BITS+PHASE_SUB_BITS:0] hphase_acc, next_hphase_acc, hphase_inc;
  logic [PHASE_BITS-1:0] hphase_idx;
  assign hphase_idx = hphase_acc[PHASE_BITS+PHASE_SUB_BITS-1:PHASE_SUB_BITS];
  assign next_hphase_acc = hphase_acc + hphase_inc;

  always_ff @(posedge clk_pixel) begin
    if (rst | out_eol) hphase_acc <= 0;
    else hphase_acc <= next_hphase_acc;
  end

  assign in_req = linefill_act & (hphase_acc[PHASE_BITS+PHASE_SUB_BITS] ^ next_hphase_acc[PHASE_BITS+PHASE_SUB_BITS]);

  logic signed [COEFF_BITS-1:0] hh0, hh1, hh2, hh3;
  dpram #(
    .ADDR_WIDTH(PHASE_BITS),
    .DATA_WIDTH(COEFF_BITS*4),
    .INIT_FILE(HCOEFFS_INIT_MEM)
  ) u_hcoeffs_ram (
    .rd_clk(clk_pixel),
    .rd_addr(hphase_idx),
    .rd_data({hh0, hh1, hh2, hh3}),
    .wr_clk(clk_sys),
    .wr_addr(bus_addr[31:3]),
    .wr_data({bus_wdata[7:0], bus_wdata_prev}),
    .wr_en(bus_wen && bus_addr[2] && (bus_addr[31:28] == 4'h5))
  );

  // hphase_acc lives in [hx_p0..hx_p1] whenever hphase_acc advances beyond hx_p1
  // we shift in a new pixel so that hx_p1 shifts back to hx_p0 and hphase_acc
  // is again inside the interval.
  always_ff @(posedge clk_pixel) begin
    if (in_valid) begin
      hx_m1 <= hx_p0;
      hx_p0 <= hx_p1;
      hx_p1 <= hx_p2;
      hx_p2 <= in_rgb;
    end
  end

  // Red
  dot_clamp u_hdot_red(
    .clk(clk_pixel),
    .x0(hx_m1.r),
    .x1(hx_p0.r),
    .x2(hx_p1.r),
    .x3(hx_p2.r),
    .h0(hh0),
    .h1(hh1),
    .h2(hh2),
    .h3(hh3),
    .y(hout_rgb.r)
  );
  // Green
  dot_clamp u_hdot_green(
    .clk(clk_pixel),
    .x0(hx_m1.g),
    .x1(hx_p0.g),
    .x2(hx_p1.g),
    .x3(hx_p2.g),
    .h0(hh0),
    .h1(hh1),
    .h2(hh2),
    .h3(hh3),
    .y(hout_rgb.g)
  );
  // Blue
  dot_clamp u_hdot_blue(
    .clk(clk_pixel),
    .x0(hx_m1.b),
    .x1(hx_p0.b),
    .x2(hx_p1.b),
    .x3(hx_p2.b),
    .h0(hh0),
    .h1(hh1),
    .h2(hh2),
    .h3(hh3),
    .y(hout_rgb.b)
  );

  //
  // Vertical upscaling
  //

  logic [PHASE_BITS+PHASE_SUB_BITS:0] vphase_acc, next_vphase_acc, vphase_inc;
  logic [PHASE_BITS-1:0] vphase_idx;
  assign vphase_idx = vphase_acc[PHASE_BITS+PHASE_SUB_BITS-1:PHASE_SUB_BITS];
  assign next_vphase_acc = vphase_acc + vphase_inc;

  always_ff @(posedge clk_pixel) begin
    if (rst | out_sof) vphase_acc <= 0;
    else if (cntr == OUTPUT_WIDTH_PX - 1) vphase_acc <= next_vphase_acc;
  end

  logic [2:0] linefill_idx;
  logic linefill_act, linefill_act_prev;
  assign in_eol = linefill_act_prev & ~linefill_act;
  always_ff @(posedge clk_pixel) begin
    linefill_act_prev <= linefill_act;
    if (rst) begin
      linefill_idx <= 0;
      linefill_act <= 1;
    end
    else if (cntr == OUTPUT_WIDTH_PX - 1) begin
      linefill_act <= 0;
      if (vphase_acc[PHASE_BITS+PHASE_SUB_BITS] ^ next_vphase_acc[PHASE_BITS+PHASE_SUB_BITS]) begin
        linefill_act <= 1;
        linefill_idx <= (linefill_idx == 4) ? 0 : linefill_idx + 1;
      end
    end
  end

  rgb_t linebufs_rgb[0:4];
  genvar gi;
  generate
    for (gi = 0; gi < 5; gi = gi + 1) begin : linebuf
      dpram #(
        .ADDR_WIDTH($clog2(OUTPUT_WIDTH_PX)),
        .DATA_WIDTH($bits(rgb_t))
      ) u_linebuf (
        .rd_clk(clk_pixel),
        .rd_addr(cntr), // XXX: better name
        .rd_data(linebufs_rgb[gi]),
        .wr_clk(clk_pixel),
        .wr_addr(cntr), // XXX: dito
        .wr_data(hout_rgb),
        .wr_en(linefill_act && (linefill_idx == gi))
      );
    end
  endgenerate

  rgb_t vx_m1, vx_p0, vx_p1, vx_p2;

  assign vx_m1 = linebufs_rgb[(linefill_idx + 1) % 5];
  assign vx_p0 = linebufs_rgb[(linefill_idx + 2) % 5];
  assign vx_p1 = linebufs_rgb[(linefill_idx + 3) % 5];
  assign vx_p2 = linebufs_rgb[(linefill_idx + 4) % 5];

  logic signed [COEFF_BITS-1:0] vh0, vh1, vh2, vh3;
  dpram #(
    .ADDR_WIDTH(PHASE_BITS),
    .DATA_WIDTH(COEFF_BITS*4),
    .INIT_FILE(VCOEFFS_INIT_MEM)
  ) u_vcoeffs_ram (
    .rd_clk(clk_pixel),
    .rd_addr(vphase_idx),
    .rd_data({vh0, vh1, vh2, vh3}),
    .wr_clk(clk_sys),
    .wr_addr(bus_addr[31:3]),
    .wr_data({bus_wdata[7:0], bus_wdata_prev}),
    .wr_en(bus_wen && bus_addr[2] && (bus_addr[31:28] == 4'h6))
  );

  // Red
  dot_clamp u_vdot_red(
    .clk(clk_pixel),
    .x0(vx_m1.r),
    .x1(vx_p0.r),
    .x2(vx_p1.r),
    .x3(vx_p2.r),
    .h0(vh0),
    .h1(vh1),
    .h2(vh2),
    .h3(vh3),
    .y(vout_rgb.r)
  );
  // Green
  dot_clamp u_vdot_green(
    .clk(clk_pixel),
    .x0(vx_m1.g),
    .x1(vx_p0.g),
    .x2(vx_p1.g),
    .x3(vx_p2.g),
    .h0(vh0),
    .h1(vh1),
    .h2(vh2),
    .h3(vh3),
    .y(vout_rgb.g)
  );
  // Blue
  dot_clamp u_vdot_blue(
    .clk(clk_pixel),
    .x0(vx_m1.b),
    .x1(vx_p0.b),
    .x2(vx_p1.b),
    .x3(vx_p2.b),
    .h0(vh0),
    .h1(vh1),
    .h2(vh2),
    .h3(vh3),
    .y(vout_rgb.b)
  );

  logic [$clog2(OUTPUT_WIDTH_PX)-1:0] cntr;
  always_ff @(posedge clk_pixel) begin
    if (out_eol) cntr <= 0;
    else if (cntr == OUTPUT_WIDTH_PX - 1) cntr <= 0;
    else cntr <= cntr + 1;
  end

  assign hphase_inc = (1 << (PHASE_BITS + PHASE_SUB_BITS)) / (OUTPUT_WIDTH_PX / INPUT_WIDTH_PX);
  assign vphase_inc = (1 << (PHASE_BITS + PHASE_SUB_BITS)) / (OUTPUT_HEIGHT_PX / INPUT_HEIGHT_PX);

endmodule
