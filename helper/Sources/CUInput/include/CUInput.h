#ifndef CUINPUT_H
#define CUINPUT_H

#include <stdint.h>

/// Creates a uinput virtual keyboard that can send `count` key codes. Returns its file
/// descriptor, or -errno. The uinput ioctls are macros Swift can't import, hence C.
int cuinput_create_keyboard(const char *path, const char *name, const uint16_t *keys, int count);

/// Writes one key event followed by a sync report. Returns 0, or -errno.
int cuinput_key(int fd, uint16_t code, int down);

/// Removes the virtual keyboard and closes it.
void cuinput_destroy(int fd);

#endif
