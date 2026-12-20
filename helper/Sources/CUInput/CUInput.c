#include "CUInput.h"

#include <errno.h>
#include <fcntl.h>
#include <linux/uinput.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

int cuinput_create_keyboard(const char *path, const char *name, const uint16_t *keys, int count) {
    int fd = open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return -errno;
    if (ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0) goto fail;
    for (int i = 0; i < count; i++) {
        if (ioctl(fd, UI_SET_KEYBIT, keys[i]) < 0) goto fail;
    }
    struct uinput_setup setup;
    memset(&setup, 0, sizeof setup);
    setup.id.bustype = BUS_VIRTUAL;
    strncpy(setup.name, name, UINPUT_MAX_NAME_SIZE - 1);
    if (ioctl(fd, UI_DEV_SETUP, &setup) < 0) goto fail;
    if (ioctl(fd, UI_DEV_CREATE) < 0) goto fail;
    return fd;
fail:;
    int error = errno;
    close(fd);
    return -error;
}

static int emit(int fd, uint16_t type, uint16_t code, int32_t value) {
    struct input_event event;
    memset(&event, 0, sizeof event);
    event.type = type;
    event.code = code;
    event.value = value;
    return write(fd, &event, sizeof event) == (ssize_t)sizeof event ? 0 : -errno;
}

int cuinput_key(int fd, uint16_t code, int down) {
    int result = emit(fd, EV_KEY, code, down ? 1 : 0);
    return result ? result : emit(fd, EV_SYN, SYN_REPORT, 0);
}

void cuinput_destroy(int fd) {
    ioctl(fd, UI_DEV_DESTROY);
    close(fd);
}
