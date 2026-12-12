/*
 * Host implementation of the osd.h interface using ncurses.
 *
 * Mirrors the real OSD: a 64x32 character buffer where bit 7 of a cell means "inverted".
 * osd_flush() renders the buffer inside a frame; osd_enable(0) hides it.
 */
#include <ncurses.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

#include "osd.h"
#include "osd_host.h"

#define OSD_ROWS ODS_HEIGHT
#define ORIGIN_Y 1
#define ORIGIN_X 1

static char osdbuf[OSD_WIDTH * OSD_ROWS];
static int curses_up = 0;
static int osd_on = 0;
static char status[128];

static void curses_start(void) {
  if (curses_up)
    return;
  initscr();
  cbreak();
  noecho();
  keypad(stdscr, TRUE);
  curs_set(0);
  if (has_colors()) {
    start_color();
    use_default_colors();
  }
  curses_up = 1;
}

static void curses_stop(void) {
  if (!curses_up)
    return;
  endwin();
  curses_up = 0;
}

static void render(void) {
  erase();
  if (osd_on) {
    WINDOW *frame = derwin(stdscr, OSD_ROWS + 2, OSD_WIDTH + 2, 0, 0);
    box(frame, 0, 0);
    delwin(frame);
    mvprintw(0, 2, " OSD %dx%d ", OSD_WIDTH, OSD_ROWS);
    for (int y = 0; y < OSD_ROWS; y++) {
      for (int x = 0; x < OSD_WIDTH; x++) {
        unsigned char c = (unsigned char)osdbuf[y * OSD_WIDTH + x];
        char ch = c & 0x7f;
        if (ch < 32)
          ch = ' ';
        if (c & 0x80)
          attron(A_REVERSE);
        mvaddch(ORIGIN_Y + y, ORIGIN_X + x, ch);
        if (c & 0x80)
          attroff(A_REVERSE);
      }
    }
  }
  mvprintw(OSD_ROWS + 2, 0, "%s", status);
  mvprintw(OSD_ROWS + 3, 0, "Arrows: move/select   Enter: select   Backspace/Esc: back   q: quit");
  refresh();
}

int osd_printf(unsigned x, unsigned y, const char *fmt, ...) {
  if (x >= OSD_WIDTH || y >= OSD_ROWS)
    return 0;
  va_list ap;
  va_start(ap, fmt);
  int rc = vsnprintf(&osdbuf[y * OSD_WIDTH + x], OSD_WIDTH - x, fmt, ap);
  va_end(ap);
  return rc;
}

void osd_invert(unsigned x, unsigned y, unsigned len) {
  if (x >= OSD_WIDTH || y >= OSD_ROWS)
    return;
  if (len > OSD_WIDTH - x)
    len = OSD_WIDTH - x;
  for (unsigned i = 0; i < len; i++)
    osdbuf[y * OSD_WIDTH + x + i] ^= 0x80;
}

void osd_clear(void) { memset(osdbuf, 0, sizeof(osdbuf)); }

void osd_flush(void) {
  curses_start();
  render();
}

void osd_enable(int enable) {
  curses_start();
  osd_on = enable != 0;
  render();
}

void osd_host_status(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(status, sizeof(status), fmt, ap);
  va_end(ap);
  if (curses_up)
    render();
}

int osd_host_getkey(void) {
  curses_start();
  return getch();
}

/* Restore the terminal on exit. */
__attribute__((destructor)) static void osd_host_cleanup(void) { curses_stop(); }
