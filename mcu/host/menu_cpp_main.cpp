/* Host demo: C++ menu on top of the ncurses OSD mock. */
#include <ncurses.h>

#include <cstdint>
#include <cstdio>

#include "json_glaze.h"
#include "ui.h"

extern "C" {
#include "fpga_prg.h"
#include "fpga_spi.h"
#include "osd.h"
#include "osd_host.h"

// Bus writes are logged to bus.log (follow with `tail -f bus.log` in another
// terminal); stdout/stderr can't be used while ncurses owns the screen.
static FILE *log = std::fopen("bus.log", "w");

int fpga_bus_write32(uint32_t addr, uint32_t value) {
  if (!log)
    return -1;
  std::fprintf(log, "fpga_bus_write32: 0x%08x = 0x%08x\n", static_cast<unsigned>(addr),
               static_cast<unsigned>(value));
  std::fflush(log);
  return 0;
}

int fpga_bus_write_file(uint32_t addr, const char *path) {
  if (!log)
    return -1;
  std::fprintf(log, "fpga_bus_write_file: 0x%08x <= file %s\n", static_cast<unsigned>(addr), path);
  std::fflush(log);
  return 0;
}

int fpga_bus_read32(uint32_t addr, uint32_t *data) {
  if (!log)
    return -1;
  std::fprintf(log, "fpga_bus_read32: 0x%08x\n", static_cast<unsigned>(addr));
  std::fflush(log);
  *data = 0xcafef00d;
  return 0;
}

int fpga_program_path(const char *binpath) {
  if (!log)
    return -1;
  std::fprintf(log, "fpga_program_path: %s\n", binpath);
  std::fflush(log);
  return 0;
}

void leds_set_ctrl(uint8_t port, uint32_t rgb) {
  (void)port;
  (void)rgb;
}
} // extern "C"

void app_thread(void *p1, void *p2, void *p3);

int main(int argc, char **argv) {
  (void)argc;
  (void)argv;

  osd_enable(1);
  app_thread(NULL, NULL, NULL);
  osd_enable(0);

  return 0;
}
