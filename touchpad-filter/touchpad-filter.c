#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <libevdev/libevdev-uinput.h>
#include <libevdev/libevdev.h>
#include <linux/input.h>
#include <math.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define SLOTS 10

enum status { NONE, PENDING, ACCEPTED };

struct contact {
    int id, x, y, tool;
    int x0, y0;
    double since;
    enum status status;
    int sent;
};

static struct contact contacts[SLOTS];
static int slots = 5, slot;
static int pressure, left, right, middle;
static int timestamp, has_timestamp;
static double units_per_mm = 31;
static int press = 6;
static double travel = 0.7, hold = 0.1;
static struct libevdev_uinput *out;
static struct libevdev *src;

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static void put(unsigned type, unsigned code, int value) {
    libevdev_uinput_write_event(out, type, code, value);
}

static int is_palm(const struct contact *c) { return c->tool == MT_TOOL_PALM; }

static void decide(double t) {
    int fingers = 0;
    for (int i = 0; i < slots; i++)
        if (contacts[i].status != NONE && !is_palm(&contacts[i])) fingers++;
    for (int i = 0; i < slots; i++) {
        struct contact *c = &contacts[i];
        if (c->status != PENDING) continue;
        double dx = c->x - c->x0, dy = c->y - c->y0;
        if (is_palm(c) || fingers > 1 || left || right || middle || pressure >= press ||
            sqrt(dx * dx + dy * dy) >= travel * units_per_mm || t - c->since >= hold)
            c->status = ACCEPTED;
    }
}

static void emit(void) {
    int count = 0, first = -1;
    for (int i = 0; i < slots; i++) {
        struct contact *c = &contacts[i];
        if (c->status == ACCEPTED) {
            put(EV_ABS, ABS_MT_SLOT, i);
            if (!c->sent) put(EV_ABS, ABS_MT_TRACKING_ID, c->id);
            put(EV_ABS, ABS_MT_TOOL_TYPE, c->tool);
            put(EV_ABS, ABS_MT_POSITION_X, c->x);
            put(EV_ABS, ABS_MT_POSITION_Y, c->y);
            c->sent = 1;
            count++;
            if (first < 0) first = i;
        } else if (c->sent) {
            put(EV_ABS, ABS_MT_SLOT, i);
            put(EV_ABS, ABS_MT_TRACKING_ID, -1);
            c->sent = 0;
        }
    }
    put(EV_KEY, BTN_TOUCH, count > 0);
    put(EV_KEY, BTN_TOOL_FINGER, count == 1);
    put(EV_KEY, BTN_TOOL_DOUBLETAP, count == 2);
    put(EV_KEY, BTN_TOOL_TRIPLETAP, count == 3);
    put(EV_KEY, BTN_TOOL_QUADTAP, count == 4);
    put(EV_KEY, BTN_TOOL_QUINTTAP, count >= 5);
    if (first >= 0) {
        put(EV_ABS, ABS_X, contacts[first].x);
        put(EV_ABS, ABS_Y, contacts[first].y);
    }
    put(EV_KEY, BTN_LEFT, left);
    put(EV_KEY, BTN_RIGHT, right);
    put(EV_KEY, BTN_MIDDLE, middle);
    if (has_timestamp) put(EV_MSC, MSC_TIMESTAMP, timestamp);
    put(EV_SYN, SYN_REPORT, 0);
}

static void take(const struct input_event *e) {
    if (e->type == EV_ABS) {
        struct contact *c = &contacts[slot];
        switch (e->code) {
        case ABS_MT_SLOT:
            if (e->value >= 0 && e->value < slots) slot = e->value;
            break;
        case ABS_MT_TRACKING_ID:
            if (e->value < 0) {
                c->status = NONE;
                c->id = -1;
            } else {
                c->id = e->value;
                c->status = PENDING;
                c->since = now();
                c->tool = MT_TOOL_FINGER;
            }
            break;
        case ABS_MT_POSITION_X:
            c->x = e->value;
            break;
        case ABS_MT_POSITION_Y:
            c->y = e->value;
            break;
        case ABS_MT_TOOL_TYPE:
            c->tool = e->value;
            break;
        case ABS_MT_PRESSURE:
        case ABS_PRESSURE:
            pressure = e->value;
            break;
        }
    } else if (e->type == EV_KEY) {
        if (e->code == BTN_LEFT) left = e->value;
        if (e->code == BTN_RIGHT) right = e->value;
        if (e->code == BTN_MIDDLE) middle = e->value;
    } else if (e->type == EV_MSC && e->code == MSC_TIMESTAMP) {
        timestamp = e->value;
        has_timestamp = 1;
    }
}

static int fresh[SLOTS];

static void frame_begin(void) {
    for (int i = 0; i < slots; i++) fresh[i] = contacts[i].status == PENDING ? contacts[i].id : -2;
}

static double last_in, last_out;

static void pace(double stamp) {
    double gap = stamp - last_in;
    last_in = stamp;
    if (gap > 0 && gap < 0.05) {
        double wait = last_out + gap - now();
        if (wait > 0 && wait < 0.02) {
            struct timespec t = {0, (long)(wait * 1e9)};
            nanosleep(&t, NULL);
        }
    }
}

static void frame_end(double stamp) {
    pace(stamp);
    for (int i = 0; i < slots; i++) {
        struct contact *c = &contacts[i];
        if (c->status == PENDING && fresh[i] != c->id) {
            c->x0 = c->x;
            c->y0 = c->y;
        }
    }
    decide(now());
    emit();
    last_out = now();
}

static struct libevdev *find(void) {
    DIR *dir = opendir("/dev/input");
    struct dirent *entry;
    if (!dir) return NULL;
    while ((entry = readdir(dir))) {
        char path[300];
        struct libevdev *dev;
        if (strncmp(entry->d_name, "event", 5)) continue;
        snprintf(path, sizeof path, "/dev/input/%s", entry->d_name);
        int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;
        if (libevdev_new_from_fd(fd, &dev) < 0) {
            close(fd);
            continue;
        }
        const char *phys = libevdev_get_phys(dev);
        if (libevdev_get_id_vendor(dev) == 0x093a && libevdev_get_id_product(dev) == 0x4f05 &&
            libevdev_has_event_code(dev, EV_ABS, ABS_MT_SLOT) && phys && *phys) {
            closedir(dir);
            return dev;
        }
        libevdev_free(dev);
        close(fd);
    }
    closedir(dir);
    return NULL;
}

static int clone(void) {
    struct libevdev *dev = libevdev_new();
    static const unsigned keys[] = {BTN_LEFT, BTN_RIGHT, BTN_MIDDLE, BTN_TOUCH, BTN_TOOL_FINGER, BTN_TOOL_DOUBLETAP,
                                    BTN_TOOL_TRIPLETAP, BTN_TOOL_QUADTAP, BTN_TOOL_QUINTTAP};
    static const unsigned axes[] = {ABS_X, ABS_Y, ABS_MT_SLOT, ABS_MT_POSITION_X, ABS_MT_POSITION_Y, ABS_MT_TOOL_TYPE,
                                    ABS_MT_TRACKING_ID};
    char name[160];
    snprintf(name, sizeof name, "%s filtered", libevdev_get_name(src));
    libevdev_set_name(dev, name);
    libevdev_set_id_bustype(dev, libevdev_get_id_bustype(src));
    libevdev_set_id_vendor(dev, libevdev_get_id_vendor(src));
    libevdev_set_id_product(dev, libevdev_get_id_product(src));
    libevdev_set_id_version(dev, libevdev_get_id_version(src));
    for (unsigned prop = 0; prop < INPUT_PROP_CNT; prop++)
        if (libevdev_has_property(src, prop)) libevdev_enable_property(dev, prop);
    for (unsigned i = 0; i < sizeof keys / sizeof *keys; i++)
        if (libevdev_has_event_code(src, EV_KEY, keys[i])) libevdev_enable_event_code(dev, EV_KEY, keys[i], NULL);
    for (unsigned i = 0; i < sizeof axes / sizeof *axes; i++)
        if (libevdev_has_event_code(src, EV_ABS, axes[i]))
            libevdev_enable_event_code(dev, EV_ABS, axes[i], libevdev_get_abs_info(src, axes[i]));
    if (libevdev_has_event_code(src, EV_MSC, MSC_TIMESTAMP)) libevdev_enable_event_code(dev, EV_MSC, MSC_TIMESTAMP, NULL);
    int err = libevdev_uinput_create_from_device(dev, LIBEVDEV_UINPUT_OPEN_MANAGED, &out);
    libevdev_free(dev);
    return err;
}

int main(int argc, char **argv) {
    for (int i = 1; i + 1 < argc; i += 2) {
        if (!strcmp(argv[i], "--press")) press = atoi(argv[i + 1]);
        else if (!strcmp(argv[i], "--travel")) travel = atof(argv[i + 1]);
        else if (!strcmp(argv[i], "--hold")) hold = atof(argv[i + 1]) / 1000;
        else {
            fprintf(stderr, "usage: touchpad-filter [--press N] [--travel MM] [--hold MS]\n");
            return 2;
        }
    }
    src = find();
    if (!src) {
        fprintf(stderr, "touchpad-filter: touchpad not found or not readable\n");
        return 1;
    }
    const struct input_absinfo *x = libevdev_get_abs_info(src, ABS_MT_POSITION_X);
    const struct input_absinfo *s = libevdev_get_abs_info(src, ABS_MT_SLOT);
    if (x && x->resolution > 0) units_per_mm = x->resolution;
    if (s && s->maximum + 1 < SLOTS) slots = s->maximum + 1;
    for (int i = 0; i < SLOTS; i++) contacts[i].id = -1;
    int err = clone();
    if (err < 0) {
        fprintf(stderr, "touchpad-filter: cannot create the filtered device: %s\n", strerror(-err));
        return 1;
    }
    if (libevdev_grab(src, LIBEVDEV_GRAB) < 0) {
        fprintf(stderr, "touchpad-filter: cannot take the touchpad: %s\n", strerror(errno));
        return 1;
    }
    fprintf(stderr, "touchpad-filter: press %d, travel %.2f mm, hold %.0f ms\n", press, travel, hold * 1000);
    struct pollfd fd = {.fd = libevdev_get_fd(src), .events = POLLIN};
    frame_begin();
    for (;;) {
        double wait = -1, t = now();
        for (int i = 0; i < slots; i++)
            if (contacts[i].status == PENDING) {
                double left_s = contacts[i].since + hold - t;
                if (wait < 0 || left_s < wait) wait = left_s < 0 ? 0 : left_s;
            }
        int ready = poll(&fd, 1, wait < 0 ? -1 : (int)(wait * 1000) + 1);
        if (ready < 0 && errno != EINTR) return 1;
        if (ready == 0) {
            decide(now());
            emit();
            continue;
        }
        if (fd.revents & (POLLHUP | POLLERR)) return 1;
        struct input_event e;
        int rc, flag = LIBEVDEV_READ_FLAG_NORMAL;
        for (;;) {
            rc = libevdev_next_event(src, flag, &e);
            if (rc == LIBEVDEV_READ_STATUS_SYNC) flag = LIBEVDEV_READ_FLAG_SYNC;
            else if (rc == -EAGAIN) {
                if (flag == LIBEVDEV_READ_FLAG_SYNC) {
                    flag = LIBEVDEV_READ_FLAG_NORMAL;
                    continue;
                }
                break;
            } else if (rc < 0) return 1;
            if (e.type == EV_SYN && e.code == SYN_REPORT) {
                frame_end((double)e.input_event_sec + (double)e.input_event_usec / 1e6);
                frame_begin();
            } else take(&e);
        }
    }
}
