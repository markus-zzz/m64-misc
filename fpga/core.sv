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

module core_fb_top(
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

  //
  // Frame buffer reader
  //
  logic [31:0] fbr_burst_addr;
  logic  [7:0] fbr_burst_len;
  logic [31:0] fbr_burst_wdata;
  logic [31:0] fbr_burst_rdata;
  logic        fbr_burst_req;
  logic        fbr_burst_wen;
  logic        fbr_burst_ack;

  fb_reader u_fbr(
    .clk_sys(clk_sys),
    .clk_pixel(clk_pixel),
    .rst(rst), // clk_sys domain
    // PSRAM Burst interface (clk_sys)
    .psram_burst_addr(fbr_burst_addr),
    .psram_burst_len(fbr_burst_len),
    .psram_burst_rdata(psram0_burst_rdata),
    .psram_burst_req(fbr_burst_req),
    .psram_burst_wen(fbr_burst_wen),
    .psram_burst_ack(fbr_burst_ack),
    // Video interface (clk_pixel)
    .cx(cx),
    .cy(cy),
    .vsync(vsync),
    .hsync(hsync),
    .rgb(rgb)
  );

  //
  // Frame buffer writer
  //
  logic [31:0] fbw_burst_addr;
  logic  [7:0] fbw_burst_len;
  logic [31:0] fbw_burst_wdata;
  logic [31:0] fbw_burst_rdata;
  logic        fbw_burst_req;
  logic        fbw_burst_wen;
  logic        fbw_burst_ack;

  fb_writer u_fbw(
    .clk_sys(clk_sys),
    .rst(rst), // clk_sys domain
    // PSRAM Burst interface (clk_sys)
    .psram_burst_addr(fbw_burst_addr),
    .psram_burst_len(fbw_burst_len),
    .psram_burst_wdata(psram0_burst_wdata),
    .psram_burst_req(fbw_burst_req),
    .psram_burst_wen(fbw_burst_wen),
    .psram_burst_ack(fbw_burst_ack)
  );

  logic fbr_grant;
  always_ff @(posedge clk_sys) begin
    if (rst) fbr_grant <= 1;
    else begin
      if (fbr_burst_req & ~fbw_burst_req) fbr_grant <= 1;
      else if (fbw_burst_req & ~fbr_burst_req) fbr_grant <= 0;
    end
  end

  always_comb begin
    if (fbr_grant) begin
      psram0_burst_addr = fbr_burst_addr;
      psram0_burst_len  = fbr_burst_len;
      psram0_burst_req  = fbr_burst_req;
      psram0_burst_wen  = fbr_burst_wen;
      fbr_burst_ack = psram0_burst_ack;
      fbw_burst_ack = 0;
    end else begin
      psram0_burst_addr = fbw_burst_addr;
      psram0_burst_len  = fbw_burst_len;
      psram0_burst_req  = fbw_burst_req;
      psram0_burst_wen  = fbw_burst_wen;
      fbr_burst_ack = 0;
      fbw_burst_ack = psram0_burst_ack;
    end
  end

endmodule

module fb_reader(
  input wire clk_sys,
  input wire clk_pixel,
  input wire rst, // clk_sys domain
  // PSRAM Burst interface (clk_sys)
  output logic [31:0] psram_burst_addr,
  output logic  [7:0] psram_burst_len,
  output logic [31:0] psram_burst_wdata,
  input  wire  [31:0] psram_burst_rdata,
  output logic        psram_burst_req,
  output logic        psram_burst_wen,
  input  wire         psram_burst_ack,
  // Video interface (clk_pixel)
  input wire   [11:0] cx,
  input wire   [10:0] cy,
  input wire          vsync,
  input wire          hsync,
  output logic [23:0] rgb
);

  //
  // Frame buffer
  //

  // Ensure that vsync is always seen no later than hsync if they assert
  // simultaneously in clk_pixel domain.
  logic hsync_rise, vsync_rise;
  synch #(.STAGES(3)) synch_hsync(.i(hsync), .clk(clk_sys), .rise(hsync_rise));
  synch #(.STAGES(2)) synch_vsync(.i(vsync), .clk(clk_sys), .rise(vsync_rise));

  // horizontal resolution is 1920/2=960 pixels with 16-bit color depth
  logic [31:0] fb_dword;
  logic [15:0] rgb565;
  // dpram has one cycle of read latency, so delay the half-select to match
  logic cx1_q;
  always_ff @(posedge clk_pixel) cx1_q <= cx[1];
  assign rgb565 = cx1_q ? fb_dword[31:16] : fb_dword[15:0];
  assign rgb = {rgb565[15:11], 3'b000, rgb565[10:5], 2'b00, rgb565[4:0], 3'b000};

  logic [8:0] line_wr_idx;

  typedef enum logic [2:0] { S_IDLE, S_REQ, S_RD, S_RDY } state_t;
  state_t     state;
  logic [3:0] beat;

  assign psram_burst_len = 16;
  assign psram_burst_wdata = 32'h0;
  assign psram_burst_req = (state == S_RD);
  assign psram_burst_wen = 1'b0;

  always_ff @(posedge clk_sys) begin
    if (rst) begin
      psram_burst_addr <= 0;
      state <= S_IDLE;
    end else begin
      case (state)
        //
        // Per-line fetch into the line buffer
        //
        S_IDLE: begin
          if (vsync_rise) psram_burst_addr <= 0;
          if (hsync_rise & ~cy[0]) begin
            line_wr_idx <= 0;
            state <= S_REQ;
          end
        end
        S_REQ: begin
          beat <= 0;
          state <= S_RD;
        end
        S_RD: begin
          if (psram_burst_ack) begin
            line_wr_idx <= line_wr_idx + 1;
            beat <= beat + 1;
            if (beat == 15) state <= S_RDY;
          end
        end
        S_RDY: begin
          psram_burst_addr <= psram_burst_addr + 32'h40;
          state <= line_wr_idx == 0 /* 512 */ ? S_IDLE : S_REQ;
        end
      endcase
    end
  end

  dpram #(
    .ADDR_WIDTH(9), // 512 entries
    .DATA_WIDTH(32)
  ) u_linebuf_ram (
    // pixel clock domain
    .rd_clk(clk_pixel),
    .rd_addr(cx[10:2]),
    .rd_data(fb_dword),
    // sys/psram clock domain
    .wr_clk(clk_sys),
    .wr_addr(line_wr_idx),
    .wr_data(psram_burst_rdata),
    .wr_en((state == S_RD) && psram_burst_ack)
  );

endmodule

module fb_writer(
  input wire clk_sys,
  input wire rst, // clk_sys domain
  // PSRAM Burst interface (clk_sys)
  output logic [31:0] psram_burst_addr,
  output logic  [7:0] psram_burst_len,
  output logic [31:0] psram_burst_wdata,
  input  wire  [31:0] psram_burst_rdata,
  output logic        psram_burst_req,
  output logic        psram_burst_wen,
  input  wire         psram_burst_ack
);

  typedef enum logic [2:0] { S_FILL_REQ, S_FILL_WR, S_FILL_NEXT, S_DONE } state_t;
  state_t     state;
  logic [3:0] beat;
  logic [4:0] wbeat;

  // Frame buffer layout: one 2 KiB row per video line (1125 lines incl.
  // blanking), each row is 512 dwords = 1024 RGB565 pixels (960 visible).
  localparam logic [31:0] FB_FILL_BYTES = 32'd2048 * 32'd1125;

  // Test pattern, x = pixel within row (0..1023), y = row:
  //  - white grid line on the first pixel of every 32-pixel (=one burst)
  //    column and on every 32nd row
  //  - red   = burst index within the row (coarse ramp left to right)
  //  - green = y[9:4] (ramp top to bottom)
  //  - blue  = pixel within the burst (fine ramp inside each burst)
  function automatic logic [15:0] test_pattern(input logic [9:0] x, input logic [10:0] y);
    if (x[4:0] == 0 || y[4:0] == 0) test_pattern = 16'hffff;
    else                            test_pattern = {x[9:5], y[9:4], x[4:0]};
  endfunction

  // psram_medium write protocol: the first ack (before any data is taken) is a
  // pump, then one ack per data beat where bus_wdata is sampled, then a final
  // ack from S_ACK. So the data for beat n must be presented while wbeat == n+1.
  logic [3:0] widx;
  assign widx = wbeat[3:0] - 4'd1;

  assign psram_burst_len = 16;
  assign psram_burst_wdata = {
    test_pattern({psram_burst_addr[10:6], widx, 1'b1}, psram_burst_addr[21:11]), // odd pixel  (cx[1] = 1)
    test_pattern({psram_burst_addr[10:6], widx, 1'b0}, psram_burst_addr[21:11])  // even pixel (cx[1] = 0)
  };
  assign psram_burst_req = (state == S_FILL_WR);
  assign psram_burst_wen = 1'b1;

  always_ff @(posedge clk_sys) begin
    if (rst) begin
      psram_burst_addr <= 0;
      state <= S_FILL_REQ;
    end else begin
      case (state)
        //
        // Fill PSRAM with the test pattern, one 16-dword burst at a time
        //
        S_FILL_REQ: begin
          wbeat <= 0;
          state <= S_FILL_WR;
        end
        S_FILL_WR: begin
          if (psram_burst_ack) begin
            wbeat <= wbeat + 1;
            if (wbeat == 15) state <= S_FILL_NEXT;
          end
        end
        S_FILL_NEXT: begin
          if (psram_burst_addr + 32'h40 == FB_FILL_BYTES) begin
            psram_burst_addr <= 0;
            state <= S_DONE;
          end else begin
            psram_burst_addr <= psram_burst_addr + 32'h40;
            state <= S_FILL_REQ;
          end
        end
        S_DONE: begin
        end
      endcase
    end
  end

endmodule
