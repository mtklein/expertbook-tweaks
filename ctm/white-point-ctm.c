// white-point-ctm: sets Hyprland's colour transform matrix (the white point)
// on every output, to any value, and keeps it there.
//
// ambient-display runs this and writes one line per change to its stdin:
//
//     <red> <green> <blue>      per-channel gains, 0..1 ("1 1 1" is neutral)
//
// The protocol (hyprland-ctm-control-v1) carries 24.8 fixed point, so a gain
// has 256 steps: about a mired apiece across the range.
//
// Hyprland resets the matrix to neutral when the client that set it goes
// away, so this stays running; it exits when its stdin closes. Only one
// client may control the matrix: if another already does, this
// prints "blocked" and exits with status 3.
#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <unistd.h>
#include <wayland-client.h>
#include "hyprland-ctm-control-v1-client-protocol.h"

struct output {
    struct wl_output *wl;
    uint32_t name;
    char model[128];
    struct output *next;
};

struct trim {
    char model[128];
    double gain[3];
};

static struct wl_display *display;
static struct hyprland_ctm_control_manager_v1 *manager;
static struct output *outputs;
static double gain[3] = {1, 1, 1};
static int have_gain;
static struct trim trims[16];
static int trim_count;
static struct trim fixed[16];
static int fixed_count;
static char trim_path[PATH_MAX];

static void load_trims(void) {
    trim_count = 0;
    FILE *f = fopen(trim_path, "r");
    if (!f) return;
    char text[256];
    while (trim_count < 16 && fgets(text, sizeof text, f)) {
        struct trim *t = &trims[trim_count];
        int used = 0;
        if (sscanf(text, "%lf %lf %lf %n", &t->gain[0], &t->gain[1], &t->gain[2], &used) < 3 || !used) continue;
        if (t->gain[0] < 0 || t->gain[1] < 0 || t->gain[2] < 0) continue;
        snprintf(t->model, sizeof t->model, "%s", text + used);
        t->model[strcspn(t->model, "\n")] = 0;
        if (t->model[0]) trim_count++;
    }
    fclose(f);
}

static const double *trim_for(const struct output *o) {
    static const double neutral[3] = {1, 1, 1};
    for (int i = 0; i < trim_count; i++)
        if (strstr(o->model, trims[i].model)) return trims[i].gain;
    return neutral;
}

static const double *base_for(const struct output *o) {
    for (int i = 0; i < fixed_count; i++)
        if (strstr(o->model, fixed[i].model)) return fixed[i].gain;
    return gain;
}

static void fix(const char *model, const double *gains) {
    int at = 0;
    while (at < fixed_count && strcmp(fixed[at].model, model)) at++;
    if (!gains) {
        if (at < fixed_count) fixed[at] = fixed[--fixed_count];
        return;
    }
    if (at == 16) return;
    if (at == fixed_count) fixed_count++;
    snprintf(fixed[at].model, sizeof fixed[at].model, "%s", model);
    memcpy(fixed[at].gain, gains, sizeof fixed[at].gain);
}

static void apply(void) {
    if (!manager || !have_gain) return;
    for (struct output *o = outputs; o; o = o->next) {
        const double *t = trim_for(o), *b = base_for(o);
        hyprland_ctm_control_manager_v1_set_ctm_for_output(manager, o->wl,
            wl_fixed_from_double(b[0] * t[0]), 0, 0,
            0, wl_fixed_from_double(b[1] * t[1]), 0,
            0, 0, wl_fixed_from_double(b[2] * t[2]));
    }
    hyprland_ctm_control_manager_v1_commit(manager);
    wl_display_flush(display);
}

static void geometry(void *data, struct wl_output *wl, int32_t x, int32_t y, int32_t width, int32_t height,
                     int32_t subpixel, const char *make, const char *model, int32_t transform) {
    (void)wl; (void)x; (void)y; (void)width; (void)height; (void)subpixel; (void)transform;
    struct output *o = data;
    snprintf(o->model, sizeof o->model, "%s %s", make, model);
    apply();
}
static void mode(void *data, struct wl_output *wl, uint32_t flags, int32_t width, int32_t height, int32_t refresh) {
    (void)data; (void)wl; (void)flags; (void)width; (void)height; (void)refresh;
}
static void done(void *data, struct wl_output *wl) { (void)data; (void)wl; }
static void scale(void *data, struct wl_output *wl, int32_t factor) { (void)data; (void)wl; (void)factor; }
static void named(void *data, struct wl_output *wl, const char *text) { (void)data; (void)wl; (void)text; }
static const struct wl_output_listener output_listener = {
    .geometry = geometry, .mode = mode, .done = done, .scale = scale, .name = named, .description = named,
};

static void blocked(void *data, struct hyprland_ctm_control_manager_v1 *m) {
    (void)data; (void)m;
    fprintf(stderr, "blocked\n");
    exit(3);
}
static const struct hyprland_ctm_control_manager_v1_listener manager_listener = {.blocked = blocked};

static void global(void *data, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t version) {
    (void)data;
    if (!strcmp(iface, wl_output_interface.name)) {
        struct output *o = calloc(1, sizeof *o);
        o->wl = wl_registry_bind(reg, name, &wl_output_interface, 1);
        wl_output_add_listener(o->wl, &output_listener, o);
        o->name = name;
        o->next = outputs;
        outputs = o;
        apply();  // a new screen gets the current white point too
    } else if (!strcmp(iface, hyprland_ctm_control_manager_v1_interface.name)) {
        manager = wl_registry_bind(reg, name, &hyprland_ctm_control_manager_v1_interface, version < 2 ? version : 2);
        if (version >= 2) hyprland_ctm_control_manager_v1_add_listener(manager, &manager_listener, NULL);
    }
}

static void global_remove(void *data, struct wl_registry *reg, uint32_t name) {
    (void)data; (void)reg;
    for (struct output **p = &outputs; *p; p = &(*p)->next) {
        if ((*p)->name != name) continue;
        struct output *gone = *p;
        *p = gone->next;
        wl_output_destroy(gone->wl);
        free(gone);
        break;
    }
}
static const struct wl_registry_listener registry_listener = {.global = global, .global_remove = global_remove};

static void line(char *s) {
    double r, g, b;
    int used = 0;
    if (!strncmp(s, "screen - ", 9)) {
        fix(s + 9, NULL);
        apply();
        return;
    }
    if (sscanf(s, "screen %lf %lf %lf %n", &r, &g, &b, &used) >= 3 && used) {
        double gains[3] = {r, g, b};
        if (r >= 0 && g >= 0 && b >= 0 && s[used]) fix(s + used, gains);
        apply();
        return;
    }
    if (sscanf(s, "%lf %lf %lf", &r, &g, &b) != 3) return;
    if (r < 0 || g < 0 || b < 0) return;
    gain[0] = r; gain[1] = g; gain[2] = b;
    have_gain = 1;
    apply();
}

int main(void) {
    const char *home = getenv("HOME");
    char folder[PATH_MAX];
    snprintf(trim_path, sizeof trim_path, "%s/.config/white-point-trim", home ? home : "");
    snprintf(folder, sizeof folder, "%s/.config", home ? home : "");
    char real[PATH_MAX];
    if (realpath(trim_path, real)) {
        snprintf(trim_path, sizeof trim_path, "%s", real);
        snprintf(folder, sizeof folder, "%s", real);
        char *slash = strrchr(folder, '/');
        if (slash) *slash = 0;
    }
    int watch = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (watch >= 0) inotify_add_watch(watch, folder, IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE);
    load_trims();

    display = wl_display_connect(NULL);
    if (!display) { fprintf(stderr, "no Wayland display\n"); return 1; }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    if (!manager) { fprintf(stderr, "compositor has no hyprland-ctm-control\n"); return 1; }
    wl_display_roundtrip(display);  // hear "blocked" before taking any input

    char buf[256];
    size_t used = 0;
    struct pollfd fds[3] = {{.fd = wl_display_get_fd(display), .events = POLLIN}, {.fd = STDIN_FILENO, .events = POLLIN},
                            {.fd = watch, .events = POLLIN}};
    for (;;) {
        wl_display_dispatch_pending(display);
        wl_display_flush(display);
        if (poll(fds, 3, -1) < 0) {
            if (errno == EINTR) continue;
            return 1;
        }
        if (fds[0].revents & (POLLERR | POLLHUP)) return 1;  // the compositor went away
        if (fds[0].revents & POLLIN && wl_display_dispatch(display) < 0) return 1;
        if (fds[2].revents & POLLIN) {
            char events[4096];
            while (read(watch, events, sizeof events) > 0) {}
            load_trims();
            apply();
        }
        if (fds[1].revents & (POLLIN | POLLHUP)) {
            ssize_t n = read(STDIN_FILENO, buf + used, sizeof buf - 1 - used);
            if (n <= 0) return 0;  // stdin closed: ambient-display is gone
            used += (size_t)n;
            buf[used] = 0;
            char *start = buf, *nl;
            while ((nl = strchr(start, '\n'))) {
                *nl = 0;
                line(start);
                start = nl + 1;
            }
            used = strlen(start);
            memmove(buf, start, used);
            if (used >= sizeof buf - 1) used = 0;  // a line too long to be ours
        }
    }
}
