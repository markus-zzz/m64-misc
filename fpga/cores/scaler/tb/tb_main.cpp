// Verilator bench for core_top (scaler). Drives hsync/vsync/cx/cy with 1080p
// timing, runs NUM_FRAMES frames and saves the rgb seen at each (cx,cy) as a
// PNG per frame.
#include "Vcore_top.h"
#include <cstdint>
#include <cstdio>
#include <png.h>
#include <vector>
#include <verilated.h>

#define NUM_FRAMES 5
#define W 1920
#define H 1080
#define HTOTAL 2200
#define VTOTAL 1125

struct Image {
  int w = 0, h = 0;
  std::vector<uint8_t> rgb;
}; // packed RGB8

static bool save_png(const char *path, const Image &img) {
  FILE *fp = fopen(path, "wb");
  if (!fp)
    return false;
  png_structp png =
      png_create_write_struct(PNG_LIBPNG_VER_STRING, nullptr, nullptr, nullptr);
  png_infop info = png_create_info_struct(png);
  if (setjmp(png_jmpbuf(png))) {
    png_destroy_write_struct(&png, &info);
    fclose(fp);
    return false;
  }
  png_init_io(png, fp);
  png_set_IHDR(png, info, img.w, img.h, 8, PNG_COLOR_TYPE_RGB,
               PNG_INTERLACE_NONE, PNG_COMPRESSION_TYPE_DEFAULT,
               PNG_FILTER_TYPE_DEFAULT);
  png_write_info(png, info);
  std::vector<png_const_bytep> rows(img.h);
  for (int y = 0; y < img.h; y++)
    rows[y] = img.rgb.data() + size_t(y) * img.w * 3;
  png_write_image(png, const_cast<png_bytepp>(rows.data()));
  png_write_end(png, nullptr);
  png_destroy_write_struct(&png, &info);
  fclose(fp);
  return true;
}

static Vcore_top *dut;

// One clock cycle (clk_sys and clk_pixel share the same clock here).
static void tick() {
  dut->clk_sys = dut->clk_pixel = 0;
  dut->eval();
  dut->clk_sys = dut->clk_pixel = 1;
  dut->eval();
}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  const char *prefix = argc > 1 && argv[1][0] != '+' ? argv[1] : "out";

  dut = new Vcore_top;
  dut->clk_audio = 0;
  dut->bus_addr = dut->bus_wdata = 0;
  dut->bus_wen = dut->bus_ren = 0;
  dut->psram0_burst_rdata = dut->psram1_burst_rdata = dut->psram2_burst_rdata = 0;
  dut->psram0_burst_ack = dut->psram1_burst_ack = dut->psram2_burst_ack = 0;
  dut->joybus0_ctrlr = dut->joybus1_ctrlr = dut->joybus2_ctrlr =
      dut->joybus3_ctrlr = 0;
  dut->cx = HTOTAL - 1;
  dut->cy = VTOTAL - 1;
  dut->hsync = dut->vsync = 0;
  dut->rst = 1;
  for (int i = 0; i < 4; i++)
    tick();
  dut->rst = 0;
  tick();

  Image out;
  out.w = W;
  out.h = H;
  int rc = 0;
  for (int f = 0; f < NUM_FRAMES; f++) {
    out.rgb.assign(size_t(W) * H * 3, 0);
    for (int y = 0; y < VTOTAL; y++) {
      for (int x = 0; x < HTOTAL; x++) {
        dut->cx = x;
        dut->cy = y;
        dut->hsync = (x >= W + 88 && x < W + 88 + 44);
        dut->vsync = (y >= H + 4 && y < H + 4 + 5);
        dut->clk_sys = dut->clk_pixel = 0;
        dut->eval();
        // rgb driven by the DUT for this (cx,cy)
        if (x < W && y < H) {
          size_t i = size_t(y) * W + x;
          out.rgb[i * 3 + 0] = dut->rgb >> 16;
          out.rgb[i * 3 + 1] = dut->rgb >> 8;
          out.rgb[i * 3 + 2] = dut->rgb;
        }
        dut->clk_sys = dut->clk_pixel = 1;
        dut->eval();
      }
    }
    char path[256];
    snprintf(path, sizeof path, "%s_%d.png", prefix, f);
    if (save_png(path, out))
      printf("Wrote %s\n", path);
    else {
      fprintf(stderr, "Failed to write %s\n", path);
      rc = 1;
    }
  }
  dut->final();
  delete dut;
  return rc;
}
