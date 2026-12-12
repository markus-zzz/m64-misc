#ifndef M64_OSD_HOST_H
#define M64_OSD_HOST_H

/* Host-only extras on top of osd.h. */

/* Show a one-line message below the OSD frame (e.g. what a menu action did). */
void osd_host_status(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/* Block for a key press; returns an ncurses key code (KEY_UP, '\n', ...). */
int osd_host_getkey(void);

#endif
