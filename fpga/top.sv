`default_nettype none

`ifndef FPGA_BUILD_GIT_SHA
`define FPGA_BUILD_GIT_SHA 32'h0
`endif

module top #(
  parameter string BIOS_INIT_FILE = "bios.vh" // For simulation only (HW loads the BIOS via SPI)
) (
  input wire clk_50mhz,
  inout wire [3:0] n64_ctrl_data,
  // CLOCK IC I2C
  inout wire clk_ctr_scl,
  inout wire clk_ctr_sda,
  // HDMI sink I2C
  inout wire hdmi_ddc_i2c_scl,
  inout wire hdmi_ddc_i2c_sca,
  // MCU <-> FPGA SPI interface
  input wire       mcu_spi_clk,
  input wire       mcu_spi_ncs,
  inout wire [3:0] mcu_spi_io,
  // PSRAM #0
  output wire        ps0_cen,
  output wire        ps0_clk,
  inout  wire [1:0]  ps0_dqs,
  inout  wire [15:0] ps0_dq,
  // PSRAM #1
  output wire        ps1_cen,
  output wire        ps1_clk,
  inout  wire [1:0]  ps1_dqs,
  inout  wire [15:0] ps1_dq,
  // PSRAM #2
  output wire        ps2_cen,
  output wire        ps2_clk,
  inout  wire [1:0]  ps2_dqs,
  inout  wire [15:0] ps2_dq,
  // PSRAM #3
  output wire        ps3_cen,
  output wire        ps3_clk,
  inout  wire [1:0]  ps3_dqs,
  inout  wire [15:0] ps3_dq,
  // HDMI retimer
  output wire hdmi_out_en, // Power
  output wire hdmi_tx0_oe,
  // HDMI TMDS via GTH transceivers -> SN75DP159 redriver.
  input  wire       hdmi_mgtrefclk_p,   // 148.5 MHz from external PLL
  input  wire       hdmi_mgtrefclk_n,
  output wire [2:0] hdmi_tx_p,          // 3 TMDS data lanes
  output wire [2:0] hdmi_tx_n,
  output wire       hdmi_clk_p,         // TMDS clock lane
  output wire       hdmi_clk_n
);

  // -------------------
  // Clocks
  // -------------------
  wire sys_clk_mmcm_fb;
  wire clk_sys_mmcm_locked;
  wire clk_sys_raw, clk_sys;
  wire clk_sys_90deg_raw, clk_sys_90deg;
  MMCME4_BASE #(
    .CLKIN1_PERIOD(20.000),   // 50 MHz
    .DIVCLK_DIVIDE(1),
    .CLKFBOUT_MULT_F(24.000), // VCO = 1200 MHz
     // sys_clk
    .CLKOUT1_DIVIDE(12),      // 100 MHz
    .CLKOUT1_DUTY_CYCLE(0.5),
    .CLKOUT1_PHASE(0.0),
    // sys_clk_90deg
    .CLKOUT2_DIVIDE(12),      // 100 MHz
    .CLKOUT2_DUTY_CYCLE(0.5),
    .CLKOUT2_PHASE(90.0)
  ) psram_mmcm (
    .CLKOUT1(clk_sys_raw),
    .CLKOUT2(clk_sys_90deg_raw),
    .CLKFBOUT(sys_clk_mmcm_fb),
    .LOCKED(clk_sys_mmcm_locked),
    .CLKIN1(clk_50mhz),
    .PWRDWN(1'b0), .RST(1'b0),
    .CLKFBIN(sys_clk_mmcm_fb)
  );
  BUFG bufg_clk_sys (.I(clk_sys_raw), .O(clk_sys));
  BUFG bufg_clk_sys_90deg (.I(clk_sys_90deg_raw), .O(clk_sys_90deg));

  // -------------------
  // MCU SPI interface
  // -------------------
  logic [31:0] bus_addr;
  logic [31:0] bus_rdata;
  logic [31:0] bus_wdata;
  logic        bus_ren;
  logic        bus_wen;

  spi_slave u_spi_slave (
    .clk(clk_sys),
    .spi_cs_n(mcu_spi_ncs),
    .spi_clk(mcu_spi_clk),
    .spi_io(mcu_spi_io),
    .bus_addr(bus_addr),
    .bus_rdata(bus_rdata),
    .bus_wdata(bus_wdata),
    .bus_ren(bus_ren),
    .bus_wen(bus_wen)
  );

  // sys_reg_ctrl[0] is the CPU reset (rst). Power-on/config value holds the
  // CPU in reset until the MCU explicitly releases it by writing 0. Without a
  // non-zero init the CPU is released the instant configuration completes,
  // with no guaranteed reset pulse, so PicoRV32 never loads its PC.
  logic [31:0] sys_reg_ctrl = 32'h0000_0001;
  logic [31:0] osd_ctrl;

  always_ff @(posedge clk_sys) begin
    if (bus_wen) begin
      casex (bus_addr)
        32'h1000_0000: sys_reg_ctrl <= bus_wdata;
        32'h1000_0010: osd_ctrl <= bus_wdata;
      endcase
    end
  end

  logic [31:0] scratch_ram_rdata;
  always_comb begin
    casex (bus_addr)
      32'h1000_000c: bus_rdata = `FPGA_BUILD_GIT_SHA;
      32'h1000_0100: bus_rdata = joybus_rdata; // Ctrl #0
      32'h1000_0104: bus_rdata = joybus_rdata; // Ctrl #1
      32'h1000_0108: bus_rdata = joybus_rdata; // Ctrl #2
      32'h1000_010c: bus_rdata = joybus_rdata; // Ctrl #3
      default: bus_rdata = scratch_ram_rdata;
    endcase
  end

  // Scratch RAM
  spram #(
      .ADDR_WIDTH(10),
      .DATA_WIDTH(32)
  ) u_scratch_ram (
      .clk (clk_sys),
      .addr(bus_addr[31:2]),
      .rd_data(scratch_ram_rdata),
      .wr_data(bus_wdata),
      .wr_en(bus_wen && (bus_addr[31:28] == 4'h3))
  );

  // ---------------------------------------------------------------------------
  // Free-running clock (~25 MHz) for the GT reset controller / DRP, derived
  // from the 50 MHz board clock. Must be independent of the GT.
  // ---------------------------------------------------------------------------
  wire clk_50_buf;
  BUFG bufg_50 (.I(clk_50mhz), .O(clk_50_buf));

  logic freerun_toggle = 1'b0;
  always_ff @(posedge clk_50_buf)
    freerun_toggle <= ~freerun_toggle;   // 25 MHz
  wire freerun_clk;
  BUFG bufg_freerun (.I(freerun_toggle), .O(freerun_clk));

  // ---------------------------------------------------------------------------
  // GT TX back-end. Produces txusrclk2 (37.125 MHz); we build the 148.5 MHz
  // pixel clock as 4x that with an MMCM so the symbol packer is phase-coherent.
  // ---------------------------------------------------------------------------
  wire        tx_ready;
  wire        tx_reset_done;      // gtwiz_reset_tx_done (includes CPLL lock)
  wire        tx_userclk_active;  // TX user clock network active
  // CPU-controlled GT reset. The GT powers up before the CPU configures the
  // 8T49N241, so it initially fails to lock (no valid refclk). Firmware pulses
  // this after clock config so the GT re-runs its reset/lock sequence against
  // a now-valid 148.5 MHz reference. Default asserted (hold GT in reset until
  // firmware releases it).
  logic       gt_reset = 1'b1;
  wire        txusrclk2;
  logic       clk_pixel;

  // ---------------------------------------------------------------------------
  // GT TX status, synchronized into the CPU clock domain for readback.
  // These are level signals from the GT/txusrclk2 domain; a 2-FF synchronizer
  // is sufficient. Readable at 0x2000_001C:
  //   bit0 = tx_ready          (tx_reset_done & tx_userclk_active)
  //   bit1 = tx_reset_done     (GT TX reset FSM done -> implies CPLL locked)
  //   bit2 = tx_userclk_active (TX user clock network up)
  // ---------------------------------------------------------------------------
  logic [2:0] gt_stat_meta = 3'b0;
  logic [2:0] gt_stat      = 3'b0;
  always_ff @(posedge clk_sys) begin
    gt_stat_meta <= {tx_userclk_active, tx_reset_done, tx_ready};
    gt_stat      <= gt_stat_meta;
  end

  logic [9:0] tmds_symbols [2:0];

  // MMCM: 37.125 MHz -> 148.5 MHz pixel clock.
  //   VCO = 37.125 * 24 = 891 MHz (in range); pixel = 891 / 6 = 148.5 MHz.
  wire clk_pixel_raw, mmcm_fb, mmcm_locked;
  MMCME4_BASE #(
    .CLKIN1_PERIOD(26.936),        // 37.125 MHz
    .DIVCLK_DIVIDE(1),
    .CLKFBOUT_MULT_F(24.000),      // VCO = 891 MHz
    .CLKOUT0_DIVIDE_F(6.000),      // 148.5 MHz
    .CLKOUT0_DUTY_CYCLE(0.5),
    .CLKOUT0_PHASE(0.0)
  ) pixel_mmcm (
    .CLKOUT0(clk_pixel_raw), .CLKOUT0B(),
    .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
    .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(),
    .CLKFBOUT(mmcm_fb), .CLKFBOUTB(),
    .LOCKED(mmcm_locked),
    .CLKIN1(txusrclk2),
    .PWRDWN(1'b0), .RST(~tx_ready),
    .CLKFBIN(mmcm_fb)
  );
  BUFG bufg_pixel (.I(clk_pixel_raw), .O(clk_pixel));

  // Reset for the HDMI core: released once GT is up and the pixel MMCM locks.
  logic [3:0] reset_sync = 4'hF;
  always_ff @(posedge clk_pixel or negedge mmcm_locked) begin
    if (!mmcm_locked)
      reset_sync <= 4'hF;
    else
      reset_sync <= {reset_sync[2:0], ~tx_ready};
  end
  logic hdmi_reset;
  assign hdmi_reset = reset_sync[3];

  // ---------------------------------------------------------------------------
  // Demo video + audio (mirrors hdmi/top/top.sv), now at 148.5 MHz / 1080p.
  // ---------------------------------------------------------------------------
  logic [15:0] audio_sample_word [1:0] = '{16'd0, 16'd0};
  logic clk_audio;
  logic [11:0] audio_div = 12'd0;
  logic        clk_audio_r = 1'b0;
  always_ff @(posedge clk_pixel) begin
    audio_div <= audio_div + 12'd1;
    if (audio_div == 12'd1546) begin   // ~148.5MHz / 3094 ~= 48 kHz
      audio_div   <= 12'd0;
      clk_audio_r <= ~clk_audio_r;
    end
  end
  assign clk_audio = clk_audio_r;

  logic [11:0] cx;
  logic [10:0] cy;
  logic [11:0] screen_width, frame_width;
  logic [10:0] screen_height, frame_height;
  logic [23:0] rgb, rgb_out;

  logic [2:0] tmds_unused;
  logic       tmds_clock_unused;

  logic hsync, vsync;

  hdmi #(
    .VIDEO_ID_CODE(16),          // 1080p60
    .VIDEO_REFRESH_RATE(60.0),
    .AUDIO_RATE(48000),
    .AUDIO_BIT_WIDTH(16),
    .SERIALIZE(0)                // use the external GTH serializer
  ) hdmi (
    .clk_pixel_x5(1'b0),         // unused: serialization is done by the GT
    .clk_pixel(clk_pixel),
    .clk_audio(clk_audio),
    .reset(hdmi_reset),
    .rgb(rgb_out),
    .audio_sample_word(audio_sample_word),
    .tmds(tmds_unused),
    .tmds_clock(tmds_clock_unused),
    .tmds_symbols(tmds_symbols),
    .cx(cx),
    .cy(cy),
    .frame_width(frame_width),
    .frame_height(frame_height),
    .screen_width(screen_width),
    .screen_height(screen_height),
    .hsync(hsync),
    .vsync(vsync)
  );

  // hsync/vsync are combinational in hdmi.sv; register them before they
  // cross into clk_sys so the synchronizers never see glitches.
  logic hsync_q, vsync_q;
  always_ff @(posedge clk_pixel) begin
    hsync_q <= hsync;
    vsync_q <= vsync;
  end

  hdmi_gth_tx_top gth_tx (
    .mgtrefclk_p(hdmi_mgtrefclk_p),
    .mgtrefclk_n(hdmi_mgtrefclk_n),
    .freerun_clk(freerun_clk),
    .reset(gt_reset),
    .clk_pixel(clk_pixel),
    .tmds_symbols(tmds_symbols),
    .tmds_data_p(hdmi_tx_p),
    .tmds_data_n(hdmi_tx_n),
    .tmds_clk_p(hdmi_clk_p),
    .tmds_clk_n(hdmi_clk_n),
    .tx_ready(tx_ready),
    .tx_reset_done_out(tx_reset_done),
    .tx_userclk_active_out(tx_userclk_active),
    .txusrclk2_out(txusrclk2)
  );

  logic rst;
  assign rst = sys_reg_ctrl[0];

  logic [31:0] psram_0_rdata;
  logic [31:0] psram_1_rdata;
  logic [31:0] psram_2_rdata;
  logic [31:0] psram_3_rdata;
  logic [7:0] psram_0_cfg_rdata;
  logic [7:0] psram_1_cfg_rdata;
  logic [7:0] psram_2_cfg_rdata;
  logic [7:0] psram_3_cfg_rdata;
  logic psram_0_ack;
  logic psram_1_ack;
  logic psram_2_ack;
  logic psram_3_ack;

  logic [31:0] cpu_psram_addr;
  logic [31:0] cpu_psram_wdata;
  logic [31:0] cpu_psram_rdata;
  logic        cpu_psram_req;
  logic        cpu_psram_wen;
  logic        cpu_psram_rdy;
  logic        cpu_psram_ack;
  logic [31:0] cpu_psram_0_rdata;
  logic        cpu_psram_0_ack;
  logic [31:0] cpu_psram_1_rdata;
  logic        cpu_psram_1_ack;
  logic [31:0] cpu_psram_2_rdata;
  logic        cpu_psram_2_ack;
  logic [31:0] cpu_psram_3_rdata;
  logic        cpu_psram_3_ack;

  always_comb begin
    case (cpu_psram_addr[31:28])
      4'h5: begin
        cpu_psram_rdata = cpu_psram_0_rdata;
        cpu_psram_ack = cpu_psram_0_ack;
      end
      4'h6: begin
        cpu_psram_rdata = cpu_psram_1_rdata;
        cpu_psram_ack = cpu_psram_1_ack;
      end
      4'h7: begin
        cpu_psram_rdata = cpu_psram_2_rdata;
        cpu_psram_ack = cpu_psram_2_ack;
      end
      default/* 4'h8 */: begin
        cpu_psram_rdata = cpu_psram_3_rdata;
        cpu_psram_ack = cpu_psram_3_ack;
      end
    endcase
  end

  logic [31:0] joybus_rdata;

  logic        cpu_ext_valid;
  logic        cpu_ext_ready;
  logic [31:0] cpu_ext_addr;
  logic  [3:0] cpu_ext_wstrb;
  logic [31:0] cpu_ext_wdata;
  logic [31:0] cpu_ext_rdata;

  always_comb begin
    casex (cpu_ext_addr)
      32'h58xx_xxxx: cpu_ext_rdata = psram_0_cfg_rdata;
      32'h5xxx_xxxx: cpu_ext_rdata = psram_0_rdata;
      32'h68xx_xxxx: cpu_ext_rdata = psram_1_cfg_rdata;
      32'h6xxx_xxxx: cpu_ext_rdata = psram_1_rdata;
      32'h78xx_xxxx: cpu_ext_rdata = psram_2_cfg_rdata;
      32'h7xxx_xxxx: cpu_ext_rdata = psram_2_rdata;
      32'h88xx_xxxx: cpu_ext_rdata = psram_3_cfg_rdata;
      32'h8xxx_xxxx: cpu_ext_rdata = psram_3_rdata;
      32'h9xxx_xxxx: cpu_ext_rdata = joybus_rdata;
      default: cpu_ext_rdata = 0;
    endcase
  end

  always_ff @(posedge clk_sys) begin
    if (rst) cpu_ext_ready <= 0;
    else begin
      casex (cpu_ext_addr)
        32'h5xxx_xxxx: cpu_ext_ready <= psram_0_ack & cpu_ext_valid;
        32'h6xxx_xxxx: cpu_ext_ready <= psram_1_ack & cpu_ext_valid;
        32'h7xxx_xxxx: cpu_ext_ready <= psram_2_ack & cpu_ext_valid;
        32'h8xxx_xxxx: cpu_ext_ready <= psram_3_ack & cpu_ext_valid;
        32'h9xxx_xxxx: cpu_ext_ready <= ~cpu_ext_ready & cpu_ext_valid;
        default:       cpu_ext_ready <= 0;
      endcase
    end
  end

  assign hdmi_out_en = 1'b1;
  assign hdmi_tx0_oe = 1'b1;

  logic [31:0] core_psram0_addr;
  logic  [7:0] core_psram0_len;
  logic [31:0] core_psram0_wdata;
  logic [31:0] core_psram0_rdata;
  logic        core_psram0_wen;
  logic        core_psram0_req;
  logic        core_psram0_ack;

  //
  // PSRAMs
  //
  psram_medium psram_medium_0 (
    .clk(clk_sys),
    .rst(rst | ~clk_sys_mmcm_locked),
    .clk_90deg(clk_sys_90deg),
    // ---- CFG interface ----
    .cfg_addr(cpu_ext_addr[11:8]),
    .cfg_wdata(cpu_ext_wdata[7:0]),
    .cfg_rdata(psram_0_cfg_rdata),
    .cfg_wstrb(|cpu_ext_wstrb),
    .cfg_valid(cpu_ext_valid && (cpu_ext_addr[31:24] == 8'h58)),
    .cfg_ack(psram_0_ack),
    // ---- BUS interface ----
    .bus_addr(core_psram0_addr),
    .bus_len(core_psram0_len),
    .bus_wdata(core_psram0_wdata),
    .bus_rdata(core_psram0_rdata),
    .bus_wstrb({4{core_psram0_wen}}),
    .bus_valid(core_psram0_req),
    .bus_ack(core_psram0_ack),
    // ---- PSRAM pins ----
    .ps_clk(ps0_clk),
    .ps_cen(ps0_cen),
    .ps_dq(ps0_dq),
    .ps_dqs(ps0_dqs)
  );
  psram_medium psram_medium_1 (
    .clk(clk_sys),
    .rst(rst | ~clk_sys_mmcm_locked),
    .clk_90deg(clk_sys_90deg),
    // ---- CFG interface ----
    .cfg_addr(cpu_ext_addr[11:8]),
    .cfg_wdata(cpu_ext_wdata[7:0]),
    .cfg_rdata(psram_1_cfg_rdata),
    .cfg_wstrb(|cpu_ext_wstrb),
    .cfg_valid(cpu_ext_valid && (cpu_ext_addr[31:24] == 8'h68)),
    .cfg_ack(psram_1_ack),
    // ---- BUS interface ----
    .bus_addr(cpu_psram_addr),
    .bus_len(8'h8),
    .bus_wdata(cpu_psram_wdata),
    .bus_rdata(cpu_psram_1_rdata),
    .bus_wstrb({4{cpu_psram_wen}}),
    .bus_valid(cpu_psram_req && (cpu_psram_addr[31:28] == 4'h6)),
    .bus_ack(cpu_psram_1_ack),
    // ---- PSRAM pins ----
    .ps_clk(ps1_clk),
    .ps_cen(ps1_cen),
    .ps_dq(ps1_dq),
    .ps_dqs(ps1_dqs)
  );
  psram_medium psram_medium_2 (
    .clk(clk_sys),
    .rst(rst | ~clk_sys_mmcm_locked),
    .clk_90deg(clk_sys_90deg),
    // ---- CFG interface ----
    .cfg_addr(cpu_ext_addr[11:8]),
    .cfg_wdata(cpu_ext_wdata[7:0]),
    .cfg_rdata(psram_2_cfg_rdata),
    .cfg_wstrb(|cpu_ext_wstrb),
    .cfg_valid(cpu_ext_valid && (cpu_ext_addr[31:24] == 8'h78)),
    .cfg_ack(psram_2_ack),
    // ---- BUS interface ----
    .bus_addr(cpu_psram_addr),
    .bus_len(8'h8),
    .bus_wdata(cpu_psram_wdata),
    .bus_rdata(cpu_psram_2_rdata),
    .bus_wstrb({4{cpu_psram_wen}}),
    .bus_valid(cpu_psram_req && (cpu_psram_addr[31:28] == 4'h7)),
    .bus_ack(cpu_psram_2_ack),
    // ---- PSRAM pins ----
    .ps_clk(ps2_clk),
    .ps_cen(ps2_cen),
    .ps_dq(ps2_dq),
    .ps_dqs(ps2_dqs)
  );
  psram_medium psram_medium_3 (
    .clk(clk_sys),
    .rst(rst | ~clk_sys_mmcm_locked),
    .clk_90deg(clk_sys_90deg),
    // ---- CFG interface ----
    .cfg_addr(cpu_ext_addr[11:8]),
    .cfg_wdata(cpu_ext_wdata[7:0]),
    .cfg_rdata(psram_3_cfg_rdata),
    .cfg_wstrb(|cpu_ext_wstrb),
    .cfg_valid(cpu_ext_valid && (cpu_ext_addr[31:24] == 8'h88)),
    .cfg_ack(psram_3_ack),
    // ---- BUS interface ----
    .bus_addr(cpu_psram_addr),
    .bus_len(8'h8),
    .bus_wdata(cpu_psram_wdata),
    .bus_rdata(cpu_psram_3_rdata),
    .bus_wstrb({4{cpu_psram_wen}}),
    .bus_valid(cpu_psram_req && (cpu_psram_addr[31:28] == 4'h8)),
    .bus_ack(cpu_psram_3_ack),
    // ---- PSRAM pins ----
    .ps_clk(ps3_clk),
    .ps_cen(ps3_cen),
    .ps_dq(ps3_dq),
    .ps_dqs(ps3_dqs)
  );

  //
  // N64 controllers (joybus)
  //
  wire joybus_1;
  joybus_ctrl joybus (
    .clk(clk_sys),
    .rst(rst),
    // ---- BUS interface ----
    .bus_addr(cpu_ext_addr),
    .bus_rdata(joybus_rdata),
    .bus_wdata(cpu_ext_wdata),
    .bus_wstrb((cpu_ext_valid && cpu_ext_addr[31:28] == 4'h9) ? cpu_ext_wstrb : 4'b0000),
    // ---- N64 controller pins ----
    .joybus_io(joybus_1)
  );

  //
  // On Screen Display (OSD) Overlay 64x32
  //
  on_screen_display u_osd(
    .clk_sys(clk_sys),
    .clk_pixel(clk_pixel),
    // Pixel domain
    .cx(cx),
    .cy(cy),
    .rgb_in(rgb),
    .rgb_out(rgb_out),
    // System domain bus interface
    .bus_addr(bus_addr),
    .bus_wdata(bus_wdata),
    .bus_wen(bus_wen),
    // System domain OSD controll register still set outside
    .osd_ctrl(osd_ctrl)
  );

  //
  // CPU SubSystem
  //
  logic uart_tx;
  cpu_subsystem #(
    .BIOS_INIT_FILE(BIOS_INIT_FILE)
  ) u_cpu_ss(
    .clk_sys(clk_sys),
    .rst(rst),
    // System domain bus interface
    .bus_addr(bus_addr),
    .bus_wdata(bus_wdata),
    .bus_wen(bus_wen),
    // CPU external interface
    .cpu_ext_valid(cpu_ext_valid),
    .cpu_ext_ready(cpu_ext_ready),
    .cpu_ext_addr(cpu_ext_addr),
    .cpu_ext_wstrb(cpu_ext_wstrb),
    .cpu_ext_wdata(cpu_ext_wdata),
    .cpu_ext_rdata(cpu_ext_rdata),
    // Burst interface
    .burst_addr(cpu_psram_addr),
    .burst_wdata(cpu_psram_wdata),
    .burst_rdata(cpu_psram_rdata),
    .burst_req(cpu_psram_req),
    .burst_wen(cpu_psram_wen),
    .burst_ack(cpu_psram_ack),
    // Misc
    .gt_reset(gt_reset),
    .gt_stat(gt_stat),
    .uart_tx(uart_tx),
    // CLOCK IC I2C
    .clk_ctr_scl(clk_ctr_scl),
    .clk_ctr_sda(clk_ctr_sda),
    // HDMI sink I2C
    .hdmi_ddc_i2c_scl(hdmi_ddc_i2c_scl),
    .hdmi_ddc_i2c_sca(hdmi_ddc_i2c_sca)
  );

  core_top u_core_top(
    .clk_sys(clk_sys),
    .clk_pixel(clk_pixel),
    .clk_audio(clk_audio),
    .rst(rst | gt_reset | ~mmcm_locked), // clk_sys domain
    // MCU/SPI bus interface (clk_sys)
    .bus_addr(bus_addr),
    .bus_wdata(bus_wdata),
    .bus_wen(bus_wen),
    .bus_rdata(/* XXX: connect to core_bus_rdata */),
    .bus_ren(bus_ren),
    // PSRAM #0 Burst interface (clk_sys)
    .psram0_burst_addr(core_psram0_addr),
    .psram0_burst_len(core_psram0_len),
    .psram0_burst_wdata(core_psram0_wdata),
    .psram0_burst_rdata(core_psram0_rdata),
    .psram0_burst_req(core_psram0_req),
    .psram0_burst_wen(core_psram0_wen),
    .psram0_burst_ack(core_psram0_ack),
    // PSRAM #1 Burst interface (clk_sys)
    .psram1_burst_addr(),
    .psram1_burst_wdata(),
    .psram1_burst_rdata(),
    .psram1_burst_req(),
    .psram1_burst_wen(),
    .psram1_burst_ack(),
    // PSRAM #2 Burst interface (clk_sys)
    .psram2_burst_addr(),
    .psram2_burst_wdata(),
    .psram2_burst_rdata(),
    .psram2_burst_req(),
    .psram2_burst_wen(),
    .psram2_burst_ack(),
    // Joybus controllers (clk_sys)
    .joybus0_ctrlr(joybus_rdata),
    .joybus1_ctrlr(joybus_rdata),
    .joybus2_ctrlr(joybus_rdata),
    .joybus3_ctrlr(joybus_rdata),
    // Video interface (clk_pixel)
    .cx(cx),
    .cy(cy),
    .vsync(vsync_q),
    .hsync(hsync_q),
    .rgb(rgb),
    // Audio interface (clk_audio)
    .audio_left(audio_sample_word[0]),
    .audio_right(audio_sample_word[1])
);

  assign n64_ctrl_data = {2'bzz, joybus_1, uart_tx ? 1'bz : 1'b0};

endmodule
