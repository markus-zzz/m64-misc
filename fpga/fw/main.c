#include <stdalign.h>
#include <stdarg.h>
#include <stdint.h>

#define MiB (1024 * 1024)

#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define MAX(a, b) ((a) > (b) ? (a) : (b))

volatile uint32_t *const R_UART_TX_DATA = (volatile uint32_t *)0x20000000;
volatile uint32_t *const R_UART_TX_BUSY = (volatile uint32_t *)0x20000004;

// Push-button interface. A 32-bit register covers 16 I2C buses.
#define I2C_DRIVE_Z 0x1
#define I2C_DRIVE_0 0x10000

// The two I2C registers cover SCL and SDA for up to 16 isolated I2C buses.
// The lower 16-bit of each register is push-buttons for driving 'Z' while the
// upper 16-bits are push-buttons for driving '0'. Pushing one button pops the
// other.
volatile uint32_t *const R_I2C_SCL = (volatile uint32_t *)0x20000008;
volatile uint32_t *const R_I2C_SDA = (volatile uint32_t *)0x2000000c;

// GT TX status: bit0=tx_ready, bit1=tx_reset_done(->CPLL locked), bit2=userclk_active
volatile uint32_t *const R_GT_STATUS = (volatile uint32_t *)0x2000001c;
// GT reset control (bit0: 1=assert reset, 0=release). Pulse after the clock
// chip is configured so the GT re-runs its lock sequence on a valid refclk.
volatile uint32_t *const R_GT_RESET = (volatile uint32_t *)0x20000024;

// Custom PCPI op: DMA 8 x u32 from src_ram_addr into PSRAM at
// dst_psram_addr (byte address). src must be 32-byte aligned.
static inline void psram_write_8_x_u32(uint32_t src_ram_addr, uint32_t dst_psram_addr) {
  __asm__ __volatile__(
      // .insn r opcode, funct3, funct7, rd, rs1, rs2
      ".insn r 0x0b, 1, 0x22, x0, %0, %1"
      :
      : "r"(src_ram_addr), "r"(dst_psram_addr)
      : "memory");
}
static inline void psram_read_8_x_u32(uint32_t dst_ram_addr, uint32_t src_psram_addr) {
  __asm__ __volatile__(
      // .insn r opcode, funct3, funct7, rd, rs1, rs2
      ".insn r 0x0b, 2, 0x22, x0, %0, %1"
      :
      : "r"(dst_ram_addr), "r"(src_psram_addr)
      : "memory");
}

static void uart_putchar(char c) {
  while (*R_UART_TX_BUSY)
    ;
  *R_UART_TX_DATA = c;
}

void uart_vprint(const char *fmt, va_list ap) {
  const char *p = fmt;
  while (*p != '\0') {
    if (p[0] == '%') {
      unsigned digits = 8;
      p++;
      if ('0' < p[0] && p[0] < '9') {
        digits = p[0] - '0';
        p++;
      }
      if (p[0] == 'x') {
        static const char hexdigits[] = "0123456789abcdef";
        uint32_t arg = va_arg(ap, uint32_t);
        for (unsigned i = 0; i < digits; i++) {
          uart_putchar(hexdigits[(arg >> ((digits - 1 - i) * 4)) & 0xf]);
        }
      }
    } else {
      uart_putchar(*p);
    }
    p++;
  }
}

void uart_print(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  uart_vprint(fmt, ap);
  va_end(ap);
  uart_putchar('\r');
  uart_putchar('\n');
}

void uart_print_raw(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  uart_vprint(fmt, ap);
  va_end(ap);
}

void i2c_delay() {
  for (volatile int i = 0; i < 50; i++)
    ;
}

struct i2c_dev {
  uint8_t bus_idx; // Which I2C bus is device connected to
  uint8_t addr;    // What address does it have on that bus (7-bit format)
};

const struct i2c_dev ext_clk_dev = {.bus_idx = 0, .addr = 0x7c};
const struct i2c_dev hdmi_snk_edid_dev = {.bus_idx = 1, .addr = 0x50};
const struct i2c_dev hdmi_snk_edid_seg_dev = {.bus_idx = 1, .addr = 0x30};

void i2c_start(const struct i2c_dev *dev) {
  // Ensure both lines are released high, then pull SDA low while SCL is high
  // to generate the START condition. Works for both start and repeated start.
  *R_I2C_SDA = (I2C_DRIVE_Z << dev->bus_idx);
  *R_I2C_SCL = (I2C_DRIVE_Z << dev->bus_idx);
  i2c_delay();
  *R_I2C_SDA = (I2C_DRIVE_0 << dev->bus_idx); // SDA falling edge while SCL high => START
  i2c_delay();
  *R_I2C_SCL = (I2C_DRIVE_0 << dev->bus_idx); // Pull SCL low to prepare for first data bit
  i2c_delay();
}

void i2c_stop(const struct i2c_dev *dev) {
  *R_I2C_SCL = (I2C_DRIVE_0 << dev->bus_idx);
  *R_I2C_SDA = (I2C_DRIVE_0 << dev->bus_idx);
  i2c_delay();
  *R_I2C_SCL = (I2C_DRIVE_Z << dev->bus_idx);
  i2c_delay();
  *R_I2C_SDA = (I2C_DRIVE_Z << dev->bus_idx);
  i2c_delay();
}

uint8_t i2c_write_byte(const struct i2c_dev *dev, uint8_t byte) {
  for (int i = 0; i < 8; i++) {
    *R_I2C_SCL = (I2C_DRIVE_0 << dev->bus_idx);
    i2c_delay();
    *R_I2C_SDA =
        ((byte >> (7 - i)) & 1) ? (I2C_DRIVE_Z << dev->bus_idx) : (I2C_DRIVE_0 << dev->bus_idx);
    i2c_delay();
    *R_I2C_SCL = (I2C_DRIVE_Z << dev->bus_idx);
    i2c_delay();
    i2c_delay();
  }
  // Get acknowledge from device
  *R_I2C_SCL = (I2C_DRIVE_0 << dev->bus_idx);
  *R_I2C_SDA = (I2C_DRIVE_Z << dev->bus_idx);
  i2c_delay();
  i2c_delay();
  *R_I2C_SCL = (I2C_DRIVE_Z << dev->bus_idx);
  i2c_delay();
  uint8_t ack = (*R_I2C_SDA >> dev->bus_idx) & 1;
  *R_I2C_SCL = (I2C_DRIVE_0 << dev->bus_idx); // Leave SCL low for a known state
  i2c_delay();
  return ack;
}

uint8_t i2c_read_byte(const struct i2c_dev *dev, unsigned ack) {
  uint8_t data = 0;
  *R_I2C_SDA = (I2C_DRIVE_Z << dev->bus_idx);
  for (int i = 0; i < 8; i++) {
    *R_I2C_SCL = (I2C_DRIVE_0 << dev->bus_idx);
    i2c_delay();
    *R_I2C_SCL = (I2C_DRIVE_Z << dev->bus_idx); // Release SCL high
    i2c_delay();
    data |= ((*R_I2C_SDA >> dev->bus_idx) & 1) << (7 - i); // Sample SDA while SCL is high
    i2c_delay();
  }
  // Send acknowledge to device
  *R_I2C_SCL = (I2C_DRIVE_0 << dev->bus_idx);
  *R_I2C_SDA = ack ? (I2C_DRIVE_0 << dev->bus_idx) : (I2C_DRIVE_Z << dev->bus_idx);
  i2c_delay();
  i2c_delay();
  *R_I2C_SCL = (I2C_DRIVE_Z << dev->bus_idx);
  i2c_delay();
  i2c_delay();
  *R_I2C_SCL = (I2C_DRIVE_0 << dev->bus_idx); // Leave SCL low for a known state
  i2c_delay();
  return data;
}

int ext_clock_write_reg(uint16_t addr, const uint8_t *data, unsigned count) {
  i2c_start(&ext_clk_dev);
  unsigned nack = 0;
  nack |= i2c_write_byte(&ext_clk_dev, (ext_clk_dev.addr << 1) | 0); // I2C address for write
  nack |= i2c_write_byte(&ext_clk_dev, addr >> 8);                   // MSB byte of addr
  nack |= i2c_write_byte(&ext_clk_dev, addr & 0xff);                 // LSB byte of addr
  for (unsigned i = 0; i < count; i++) {
    nack |= i2c_write_byte(&ext_clk_dev, data[i]);
  }
  if (nack) {
    uart_print("ext_clock_write_reg: NACK for addr 0x%x", addr);
  }
  i2c_stop(&ext_clk_dev);
  return nack;
}

int ext_clock_read_reg(uint16_t addr, uint8_t *data, unsigned count) {
  i2c_start(&ext_clk_dev);
  unsigned nack = 0;
  nack |= i2c_write_byte(&ext_clk_dev, (ext_clk_dev.addr << 1) | 0); // I2C address for write
  nack |= i2c_write_byte(&ext_clk_dev, addr >> 8);                   // MSB byte of addr
  nack |= i2c_write_byte(&ext_clk_dev, addr & 0xff);                 // LSB byte of addr
  if (nack) {
    uart_print("ext_clock_read_reg: NACK for addr 0x%x", addr);
  }
  i2c_start(&ext_clk_dev);                                   // Repeated Start
  i2c_write_byte(&ext_clk_dev, (ext_clk_dev.addr << 1) | 1); // I2C address for read
  for (unsigned i = 0; i < count; i++) {
    data[i] = i2c_read_byte(&ext_clk_dev, i < count - 1);
    // uart_print("addr: 0x%x data: 0x%x", addr + i, data[i]);
  }
  i2c_stop(&ext_clk_dev);
  return nack;
}

// Register configuration exported from Renesas Timing Commander.
// Config: Crystal input 40 MHz, 148.5 MHz output at Q2 LVDS

static const uint8_t timing_commander[] = {
    0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE, 0xEF, 0x00, 0x03, 0x00, 0x31, 0x00, 0x00, 0x01, 0x00,
    0x00, 0x01, 0x07, 0x00, 0x00, 0x07, 0x00, 0x00, 0x77, 0x6D, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0x03, 0x3F, 0x00, 0x28, 0x00, 0x1A, 0xCC, 0xCD, 0x00, 0x01,
    0x00, 0x00, 0xD0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00,
    0x00, 0x24, 0x22, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0B, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xE2,
    0x0A, 0x2B, 0x20, 0x00, 0x00, 0x00, 0x0B, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x27, 0xCC, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xED};

// Crude busy-wait "delay" used only to give the PLL time to acquire lock.
// Not calibrated to real time; just needs to be "long enough" (~ms range).
static void long_delay(void) {
  for (volatile uint32_t i = 0; i < 200000; i++)
    ;
}

static void ext_clock_wait_lock(void) {
  for (;;) {
    uint8_t s[1];

    // Clear the sticky alarms latched since the last check.
    // 0x0200 bits: D6=LOL_INT, D4=HOLD_INT, D1=LOS1_INT, D0=LOS0_INT (W1C).
    s[0] = 0x53; // write 1 to clear LOL | HOLD | LOS1 | LOS0
    ext_clock_write_reg(0x0200, s, 1);

    // Let it run for a while and see whether LOL re-asserts.
    long_delay();

    ext_clock_read_reg(0x0200, s, 1);
    if (s[0] & 0x40) {
      uart_print("ext_clock: PLL NOT locked (INT_STATUS 0x%x)", s[0]);
    } else {
      uart_print("ext_clock: PLL locked (INT_STATUS 0x%x)", s[0]);
      return;
    }
  }
}

void hdmi_dump_snk_edid(void) {
  // XXX: Extension count at Block 0 0x7e
  unsigned nack = 0;
  uart_print_raw("EDID dump:");
  for (unsigned j = 0; j < 2; j++) {
    // XXX: Each segment has two 128-byte blocks
    // Setup segment register
    i2c_start(&hdmi_snk_edid_seg_dev); // Repeated Start
    nack |= i2c_write_byte(&hdmi_snk_edid_seg_dev,
                           (hdmi_snk_edid_seg_dev.addr << 1) | 0); // I2C address for write
    nack |= i2c_write_byte(&hdmi_snk_edid_seg_dev, j);             // Segment
    if (nack) {
      uart_print("dump_hdmi_snk_edid_seg: NACK");
      return;
    }
    i2c_stop(&hdmi_snk_edid_seg_dev);
    // Extract one block
    i2c_start(&hdmi_snk_edid_dev);
    unsigned nack = 0;
    nack |= i2c_write_byte(&hdmi_snk_edid_dev,
                           (hdmi_snk_edid_dev.addr << 1) | 0); // I2C address for write
    nack |= i2c_write_byte(&hdmi_snk_edid_dev, 0);             // Offset byte
    if (nack) {
      uart_print("dump_hdmi_snk_edid: NACK");
      return;
    }
    i2c_start(&hdmi_snk_edid_dev);                                         // Repeated Start
    i2c_write_byte(&hdmi_snk_edid_dev, (hdmi_snk_edid_dev.addr << 1) | 1); // I2C address for read
    unsigned count = 256;
    for (unsigned i = 0; i < count; i++) {
      uint8_t data = i2c_read_byte(&hdmi_snk_edid_dev, i < count - 1);
      if (i % 16 == 0)
        uart_print("");
      uart_print_raw("%2x ", data);
    }
    i2c_stop(&hdmi_snk_edid_dev);
  }
  uart_print("");
}

void psram_dump_mode_regs() {
  // Dump PSRAM Mode Registers (MR)
  const unsigned mr_idxs[] = {0, 1, 2, 3, 4, 8};
  for (unsigned ps_idx = 0; ps_idx < 4; ps_idx++) {
    uart_print_raw("PSRAM%1x:", ps_idx);
    for (unsigned i = 0; i < sizeof(mr_idxs) / sizeof(mr_idxs[0]); i++) {
      unsigned mr_idx = mr_idxs[i];
      volatile uint8_t *mr_addr =
          (volatile uint8_t *)(0x58000000 + 0x10000000 * ps_idx + 0x100 * mr_idx);
      uart_print_raw(" MR%1x=0x%2x", mr_idx, *mr_addr);
    }
    uart_print("");
  }
}

void psram_test_array(uint32_t base, uint32_t size) {
  uint32_t __attribute__((aligned(32))) ram_buf[8];

  uint32_t fn, fn_1, fn_2;
  volatile uint32_t *p = (volatile uint32_t *)base;

  // Write Fibonacci sequence
  fn_1 = 1;
  fn_2 = 1;
  for (unsigned i = 0; i < size / sizeof(p[0]); i += 8) {
    for (unsigned j = 0; j < 8; j++) {
      fn = fn_1 + fn_2;
      ram_buf[j] = fn;
      fn_2 = fn_1;
      fn_1 = fn;
    }
    psram_write_8_x_u32((uint32_t)ram_buf, (uint32_t)&p[i]);
  }
  // Verify Fibonacci sequence
  uint32_t errors = 0;
  fn_1 = 1;
  fn_2 = 1;
  for (unsigned i = 0; i < size / sizeof(p[0]); i += 8) {
    psram_read_8_x_u32((uint32_t)ram_buf, (uint32_t)&p[i]);
    for (unsigned j = 0; j < 8; j++) {
      fn = fn_1 + fn_2;
      if (ram_buf[j] != fn) {
        // uart_print("error p[0x%x] == 0x%x ref: 0x%x", i, ram_buf[j], fn);
        errors++;
      }
      fn_2 = fn_1;
      fn_1 = fn;
    }
  }
  uart_print("Verified PSRAM at base 0x%8x size 0x%x errors 0x%x", base, size, errors);
}

int main(void) {
  // Drive Z on all I2C buses (i.e. let the pull-ups act)
  *R_I2C_SCL = 0xffff;
  *R_I2C_SDA = 0xffff;

  uart_print("---");
  uart_print("Hello from PicoRV32 inside the FPGA");
  uart_print("Testing arguments 0x%x 0x%x", 0x12345678, 0xbadc0ffe);

  uint8_t data[16];

  ext_clock_read_reg(0x0002, data, 4);
  uint16_t dev_id = ((uint16_t)data[0] << 12) | (data[1] << 4) | (data[2] >> 4);
  uart_print("ext_clock: DEV_ID: 0x%x", dev_id);
  uint16_t dash_code = ((uint16_t)(data[2] & 0xf) << 7) | (data[3] >> 1);
  uart_print("ext_clock: DASH_CODE: 0x%x", dash_code);

  ext_clock_read_reg(0x0006, data, 2);
  uint8_t uftadd = data[0];
  uart_print("ext_clock: UFTADD: 0x%x", uftadd);

  // Apply Timing Commander configuration but skip first 8 bytes as they touch
  // startup control and I2C address.
  ext_clock_write_reg(0x0008, &timing_commander[0x08], sizeof(timing_commander) - 0x08);

  // Wait for external clock PLL to lock
  long_delay();
  ext_clock_wait_lock();

  // Pulse GT reset now that stable 148.5 MHz clock is present at its refclk
  *R_GT_RESET = 1;
  long_delay();
  *R_GT_RESET = 0;
  // Wait for GT to enter locked and ready state
  // 0x1 = tx_ready, 0x2 = tx_reset_done, 0x4 = userclk_active
  uint32_t gt_status;
  do {
    gt_status = *R_GT_STATUS;
    uart_print("gt_status = 0x%x", gt_status);
  } while ((gt_status & 0x7) != 0x7);
  uart_print("GT locked and ready");
  hdmi_dump_snk_edid();

  // Enable x16 mode for all four PSRAMs
  for (unsigned i = 0; i < 4; i++) {
    volatile uint8_t *psram_mr8 = (volatile uint8_t *)(0x58000800 + i * 0x10000000);
    *psram_mr8 |= 0x40; // Enable x16
  }

  psram_dump_mode_regs();

  psram_test_array(0x50000000, 32 * MiB);
  psram_test_array(0x60000000, 32 * MiB);
  psram_test_array(0x70000000, 32 * MiB);
  psram_test_array(0x80000000, 64 * MiB);

  uart_print(" ---- joybus ----");
  volatile uint32_t *R_JOYBUS = (volatile uint32_t *)0x90000000;
  volatile uint32_t *R_SPRITE_POS = (volatile uint32_t *)0x20010000;
  int32_t pos_x = 0, pos_y = 0;
  while (1) {
    uint32_t curr_joybus = *R_JOYBUS;
    int8_t joy_x = (curr_joybus >> 8) & 0xff;
    int8_t joy_y = curr_joybus & 0xff;

    if (curr_joybus == 0xffffffff)
      continue;

    uart_print("\rjoybus: 0x%8x x=%2x y=%2x", curr_joybus, joy_x, joy_y);

    pos_x += joy_x << 12;
    pos_x = MAX(0, pos_x);
    pos_x = MIN(pos_x, (1920 - 128 - 1) << 16);
    pos_y += -joy_y << 12;
    pos_y = MAX(0, pos_y);
    pos_y = MIN(pos_y, (1080 - 128 - 1) << 16);

    int16_t pos_x_ = pos_x >> 16;
    int16_t pos_y_ = pos_y >> 16;

    uart_print("sprite_pos x=0x%x y=0x%x", pos_x_, pos_y_);
    *R_SPRITE_POS = ((uint32_t)pos_y_ << 16) | pos_x_;
  }

  return 0;
}
