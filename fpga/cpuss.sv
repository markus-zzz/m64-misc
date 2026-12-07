`default_nettype none

module cpu_subsystem #(
  parameter string BIOS_INIT_FILE = "bios.vh" // For simulation only (HW loads the BIOS via SPI)
) (
  input wire clk_sys,
  input wire rst,
  // System domain bus interface
  input wire [31:0] bus_addr,
  input wire [31:0] bus_wdata,
  input wire        bus_wen,
  // CPU external interface
  output logic        cpu_ext_valid,
  input  wire         cpu_ext_ready,
  output logic [31:0] cpu_ext_addr,
  output logic  [3:0] cpu_ext_wstrb,
  output logic [31:0] cpu_ext_wdata,
  input  wire  [31:0] cpu_ext_rdata,
  // Burst interface
  output logic [31:0] burst_addr,
  output logic [31:0] burst_wdata,
  input  wire  [31:0] burst_rdata,
  output logic        burst_req,
  output logic        burst_wen, // XXX: Or shoudl be rreq wreq?
  input  wire         burst_ack,
  // Misc
  output logic        gt_reset,
  input  wire   [2:0] gt_stat,
  output logic uart_tx,
  // CLOCK IC I2C
  inout wire clk_ctr_scl,
  inout wire clk_ctr_sda,
  // HDMI sink I2C
  inout wire hdmi_ddc_i2c_scl,
  inout wire hdmi_ddc_i2c_sca
);

  logic cpu_mem_valid;
  logic cpu_mem_instr;
  logic cpu_mem_ready;
  logic [31:0] cpu_mem_addr;
  logic [31:0] cpu_mem_wdata;
  logic [3:0]  cpu_mem_wstrb;
  logic [31:0] cpu_mem_rdata;
  logic [31:0] ram_rdata;
  logic [31:0] ram_wdata;
  logic [31:0] rom_rdata;

  logic burst_rdy;
  logic [31:0] burst_ram_addr;

  // External CPU interface
  assign cpu_ext_valid = cpu_mem_valid;
  assign cpu_ext_addr  = cpu_mem_addr;
  assign cpu_ext_wstrb = cpu_mem_wstrb;
  assign cpu_ext_wdata = cpu_mem_wdata;

  // CPU ROM
  spram #(
    .ADDR_WIDTH(11),
    .DATA_WIDTH(32),
    .INIT_FILE(BIOS_INIT_FILE) // For simulation only (HW loads the BIOS via SPI)
  ) u_rom (
    .clk (clk_sys),
    .addr(rst ? bus_addr[31:2] : cpu_mem_addr[31:2]),
    .rd_data(rom_rdata),
    .wr_data({bus_wdata[7:0], bus_wdata[15:8], bus_wdata[23:16], bus_wdata[31:24]}),
    .wr_en(bus_wen && (bus_addr[31:16] == 16'h1001))
  );

  // CPU RAM
  assign ram_wdata = cpu_pcpi_insn_rd_burst ? burst_rdata : cpu_mem_wdata;
  genvar gi;
  generate
    for (gi = 0; gi < 4; gi = gi + 1) begin : ram
      spram #(
        .ADDR_WIDTH(10),
        .DATA_WIDTH(8)
      ) u_ram (
        .clk (clk_sys),
        .addr(mstate == M_BURST ? burst_ram_addr[31:2] : cpu_mem_addr[31:2]),
        .rd_data(ram_rdata[(gi+1)*8-1:gi*8]),
        .wr_data(ram_wdata[(gi+1)*8-1:gi*8]),
        .wr_en  (cpu_pcpi_insn_rd_burst ? burst_ack : cpu_mem_wstrb[gi] && (cpu_mem_valid && cpu_mem_addr[31:28] == 4'h1))
      );
    end
  endgenerate

  // CPU
  logic        cpu_pcpi_valid;
  logic [31:0] cpu_pcpi_insn;
  logic [31:0] cpu_pcpi_rs1;
  logic [31:0] cpu_pcpi_rs2;
  logic        cpu_pcpi_wait;
  logic        cpu_pcpi_ready;
  picorv32 #(
    .COMPRESSED_ISA(1),
    .ENABLE_PCPI(1),
    .ENABLE_MUL(1),
    .ENABLE_DIV(1)
  ) u_cpu (
    .clk(clk_sys),
    .resetn(~rst),
    // Pico Co-Processor Interface (PCPI)
    .pcpi_valid(cpu_pcpi_valid),
    .pcpi_insn (cpu_pcpi_insn),
    .pcpi_rs1  (cpu_pcpi_rs1),
    .pcpi_rs2  (cpu_pcpi_rs2),
    .pcpi_wr   (1'b0),
    .pcpi_rd   (32'h0),
    .pcpi_wait (cpu_pcpi_wait),
    .pcpi_ready(cpu_pcpi_ready),
    // PicoRV32 Native Memory Interface
    .mem_valid(cpu_mem_valid),
    .mem_instr(cpu_mem_instr),
    .mem_ready(cpu_mem_ready),
    .mem_addr (cpu_mem_addr),
    .mem_wdata(cpu_mem_wdata),
    .mem_wstrb(cpu_mem_wstrb),
    .mem_rdata(cpu_mem_rdata)
  );

  logic uart_tx_busy;

  always_comb begin
    casex (cpu_mem_addr)
      32'h0xxx_xxxx: cpu_mem_rdata = rom_rdata;
      32'h1xxx_xxxx: cpu_mem_rdata = ram_rdata;
      32'h2xxx_xx04: cpu_mem_rdata = {31'h0, uart_tx_busy};
      32'h2xxx_xx08: cpu_mem_rdata = {30'h0, hdmi_ddc_i2c_scl, clk_ctr_scl};
      32'h2xxx_xx0c: cpu_mem_rdata = {30'h0, hdmi_ddc_i2c_sca, clk_ctr_sda};
      32'h2xxx_xx1c: cpu_mem_rdata = {29'h0, gt_stat}; // GT TX status bits
      default: cpu_mem_rdata = cpu_ext_rdata;
    endcase
  end

  always_ff @(posedge clk_sys) begin
    if (rst) cpu_mem_ready <= 0;
    else begin
      casex (cpu_mem_addr)
        32'h0xxx_xxxx: cpu_mem_ready <= ~cpu_mem_ready & cpu_mem_valid;
        32'h1xxx_xxxx: cpu_mem_ready <= ~cpu_mem_ready & cpu_mem_valid;
        32'h2xxx_xxxx: cpu_mem_ready <= ~cpu_mem_ready & cpu_mem_valid;
        default:       cpu_mem_ready <= cpu_ext_ready;
      endcase
    end
  end

  // Simple UART (tx only) 8N1 at 115200
  localparam PRESCALE = 100_000_000 / 115200;
  logic [9:0] uart_tx_shift;
  logic [$clog2(PRESCALE)-1:0] prescale_cntr;
  logic [3:0] shift_cntr;

  assign uart_tx = uart_tx_shift[0];

  always_ff @(posedge clk_sys) begin
    if (rst) begin
      uart_tx_busy <= 0;
      uart_tx_shift[0] <= 1'b1; // Line idle state
    end else if (cpu_mem_valid && cpu_mem_addr == 32'h2000_0000 && cpu_mem_wstrb == 4'b1111) begin
      prescale_cntr <= 0;
      shift_cntr <= 0;
      uart_tx_shift <= {1'b1, cpu_mem_wdata[7:0], 1'b0}; // Stop, data, Start
      uart_tx_busy <= 1;
    end else begin
      prescale_cntr <= prescale_cntr + 1;
      if (prescale_cntr == PRESCALE - 1) begin
        prescale_cntr <= 0;
        shift_cntr <= shift_cntr + 1;
        uart_tx_shift <= {1'b1, uart_tx_shift[9:1]};
        if (shift_cntr == 9) begin
          uart_tx_busy <= 0;
        end
      end
    end
  end

  // The two I2C registers cover SCL and SDA for up to 16 isolated I2C buses.
  // The lower 16-bit of each register is push-buttons for driving 'Z' while the
  // upper 16-bits are push-buttons for driving '0'. Pushing one button pops the
  // other.
  logic [15:0] r_clk_ctr_scl_0;
  logic [15:0] r_clk_ctr_sda_0;

  assign clk_ctr_scl = r_clk_ctr_scl_0[0] ? 1'b0 : 1'bz;
  assign clk_ctr_sda = r_clk_ctr_sda_0[0] ? 1'b0 : 1'bz;

  assign hdmi_ddc_i2c_scl = r_clk_ctr_scl_0[1] ? 1'b0 : 1'bz;
  assign hdmi_ddc_i2c_sca = r_clk_ctr_sda_0[1] ? 1'b0 : 1'bz;

  always_ff @(posedge clk_sys) begin
    if (rst) begin
      r_clk_ctr_scl_0 <= 0;
      r_clk_ctr_sda_0 <= 0;
      gt_reset <= 1'b1; // hold GT in reset until firmware configures the clock
    end else if (cpu_mem_valid && cpu_mem_wstrb == 4'b1111) begin
      casex (cpu_mem_addr)
        32'h2000_0008:r_clk_ctr_scl_0 <= (r_clk_ctr_scl_0 & ~cpu_mem_wdata[15:0]) | cpu_mem_wdata[31:16];
        32'h2000_000c:r_clk_ctr_sda_0 <= (r_clk_ctr_sda_0 & ~cpu_mem_wdata[15:0]) | cpu_mem_wdata[31:16];
        32'h2000_0024: gt_reset <= cpu_mem_wdata[0];
      endcase
    end
  end

  // DMA burst instructions
  logic cpu_pcpi_insn_rd_burst, cpu_pcpi_insn_wr_burst;
  assign cpu_pcpi_insn_rd_burst = cpu_pcpi_valid && (cpu_pcpi_insn == 32'h44b5200b);
  assign cpu_pcpi_insn_wr_burst = cpu_pcpi_valid && (cpu_pcpi_insn == 32'h44b5100b);

  // burst write engine
  typedef enum logic [1:0] { M_IDLE, M_BURST, M_RDY } mst_t;
  mst_t mstate;
  logic [2:0]   beat;

  assign burst_addr  = cpu_pcpi_rs2;
  assign burst_wdata = ram_rdata;
  assign burst_ram_addr = {cpu_pcpi_rs1[31:5], beat[2:0], 2'b00};
  assign burst_req = (mstate == M_BURST);
  assign burst_wen = cpu_pcpi_insn_wr_burst;
  assign burst_rdy = 1'b1;

  always_ff @(posedge clk_sys) begin
    if (rst) begin
      beat <= 0;
      mstate <= M_IDLE;
    end else begin
      case (mstate)
        M_IDLE: begin
          if (cpu_pcpi_insn_rd_burst | cpu_pcpi_insn_wr_burst) begin
            beat <= 0;
            mstate <= M_BURST;
          end
        end
        M_BURST: begin
          if (burst_ack) begin // XXX: burst_pmp for pump?
            beat <= beat + 1'b1;
            if (beat == 7) begin
              mstate <= M_RDY;
            end
          end
        end
        M_RDY: begin
          mstate <= M_IDLE;
        end
      endcase
    end
  end

  assign cpu_pcpi_wait = (mstate != M_IDLE);
  assign cpu_pcpi_ready = (mstate == M_RDY);

endmodule
