`default_nettype none

module core_top(
  input wire clk_sys,
  input wire clk_pixel,
  input wire clk_audio,
  input wire rst, // clk_sys domain
  // System domain bus interface
  input wire   [31:0] bus_addr,
  input wire   [31:0] bus_wdata,
  input wire          bus_wen,
  output logic [31:0] bus_rdata,
  input wire          bus_ren,
  // System domain Joybus ctrlrs
  input wire   [31:0] joybus_ctrlr_0,
  input wire   [31:0] joybus_ctrlr_1,
  input wire   [31:0] joybus_ctrlr_2,
  input wire   [31:0] joybus_ctrlr_3,
  // Video pixel domain interface
  input wire   [11:0] cx,
  input wire   [10:0] cy,
  input wire          vsync,
  input wire          hsync,
  output logic [23:0] rgb,
  // Audio domain
  output logic [15:0] audio_left,
  output logic [15:0] audio_right
);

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
      image_pos_x <= $signed(image_pos_x) + ($signed(joybus_ctrlr_0[15:8]) >>> 4);
      image_pos_y <= $signed(image_pos_y) - ($signed(joybus_ctrlr_0[7:0]) >>> 4);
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
    joybus_ctrlr_audio[0] <= joybus_ctrlr_0;
    joybus_ctrlr_audio[1] <= joybus_ctrlr_audio[0];
    joybus_ctrlr_audio[2] <= joybus_ctrlr_audio[1];

    audio_left <= audio_array[audio_idx];
    audio_right <= audio_array[audio_idx];

    if ((joybus_ctrlr_audio[1] & ~joybus_ctrlr_audio[2]) & (1 << 29)) audio_idx <= 0;
    else if (audio_idx != 16'hffff) audio_idx <= audio_idx + 1;
  end

endmodule
