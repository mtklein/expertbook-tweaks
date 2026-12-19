#define _GNU_SOURCE
#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *names[][2] = {
    {"/run/host/os-release", "os-release"},
    {"/run/host/etc/os-release", "os-release"},
    {"/etc/os-release", "os-release"},
    {"/usr/lib/os-release", "os-release"},
    {"/sys/class/dmi/id/product_name", "product_name"},
    {"/sys/class/dmi/id/sys_vendor", "sys_vendor"},
    {"/sys/class/dmi/id/board_vendor", "board_vendor"},
    {"/sys/class/dmi/id/board_name", "board_name"},
    {"/sys/devices/virtual/dmi/id/product_name", "product_name"},
    {"/sys/devices/virtual/dmi/id/sys_vendor", "sys_vendor"},
    {"/sys/devices/virtual/dmi/id/board_vendor", "board_vendor"},
    {"/sys/devices/virtual/dmi/id/board_name", "board_name"},
};

static const char *prefixes[][2] = {
    {"/run/host/etc/ssl/certs", "/etc/ssl/certs"},
};

static const char *redirect(const char *path, char *buffer, size_t size) {
    const char *dir = getenv("GFN_FAKE_DIR");
    if (!dir || !path) return path;
    for (size_t i = 0; i < sizeof prefixes / sizeof prefixes[0]; i++) {
        size_t n = strlen(prefixes[i][0]);
        if (strncmp(path, prefixes[i][0], n) || (path[n] && path[n] != '/')) continue;
        snprintf(buffer, size, "%s%s", prefixes[i][1], path + n);
        return buffer;
    }
    for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) {
        if (strcmp(path, names[i][0])) continue;
        snprintf(buffer, size, "%s/%s", dir, names[i][1]);
        int (*real_access)(const char *, int) = dlsym(RTLD_NEXT, "access");
        return real_access(buffer, R_OK) == 0 ? buffer : path;
    }
    return path;
}

#define OPENER(name)                                                     \
    int name(const char *path, int flags, ...) {                         \
        char buffer[4096];                                               \
        int (*real)(const char *, int, ...) = dlsym(RTLD_NEXT, #name);   \
        va_list args;                                                    \
        va_start(args, flags);                                           \
        int mode = va_arg(args, int);                                    \
        va_end(args);                                                    \
        return real(redirect(path, buffer, sizeof buffer), flags, mode); \
    }

#define OPENER_AT(name)                                                      \
    int name(int dir, const char *path, int flags, ...) {                    \
        char buffer[4096];                                                   \
        int (*real)(int, const char *, int, ...) = dlsym(RTLD_NEXT, #name);  \
        va_list args;                                                        \
        va_start(args, flags);                                               \
        int mode = va_arg(args, int);                                        \
        va_end(args);                                                        \
        return real(dir, redirect(path, buffer, sizeof buffer), flags, mode); \
    }

#define FOPENER(name)                                                 \
    FILE *name(const char *path, const char *mode) {                  \
        char buffer[4096];                                            \
        FILE *(*real)(const char *, const char *) = dlsym(RTLD_NEXT, #name); \
        return real(redirect(path, buffer, sizeof buffer), mode);     \
    }

OPENER(open)
OPENER(open64)
OPENER_AT(openat)
OPENER_AT(openat64)
FOPENER(fopen)
FOPENER(fopen64)

#define STATTER(name, type)                                            \
    int name(const char *path, struct type *out) {                     \
        char buffer[4096];                                             \
        int (*real)(const char *, struct type *) = dlsym(RTLD_NEXT, #name); \
        return real(redirect(path, buffer, sizeof buffer), out);       \
    }

#define XSTATTER(name, type)                                           \
    int name(int version, const char *path, struct type *out) {        \
        char buffer[4096];                                             \
        int (*real)(int, const char *, struct type *) = dlsym(RTLD_NEXT, #name); \
        return real(version, redirect(path, buffer, sizeof buffer), out); \
    }

STATTER(stat, stat)
STATTER(stat64, stat64)
STATTER(lstat, stat)
STATTER(lstat64, stat64)
XSTATTER(__xstat, stat)
XSTATTER(__xstat64, stat64)
XSTATTER(__lxstat, stat)
XSTATTER(__lxstat64, stat64)

int access(const char *path, int mode) {
    char buffer[4096];
    int (*real)(const char *, int) = dlsym(RTLD_NEXT, "access");
    return real(redirect(path, buffer, sizeof buffer), mode);
}

DIR *opendir(const char *path) {
    char buffer[4096];
    DIR *(*real)(const char *) = dlsym(RTLD_NEXT, "opendir");
    return real(redirect(path, buffer, sizeof buffer));
}

typedef struct {
    unsigned long timestamp, config;
    int ncrtc;
    unsigned long *crtcs;
    int noutput;
    unsigned long *outputs;
} resources;

typedef struct {
    unsigned long timestamp, crtc;
    char *name;
} output_info;

static unsigned long first_output;

static void to_front(unsigned long *list, int count, unsigned long id) {
    for (int i = 1; i < count; i++) {
        if (list[i] != id) continue;
        memmove(list + 1, list, i * sizeof *list);
        list[0] = id;
        return;
    }
}

static resources *focused_first(void *display, resources *r) {
    const char *want = getenv("GFN_OUTPUT");
    output_info *(*info)(void *, resources *, unsigned long) = dlsym(RTLD_NEXT, "XRRGetOutputInfo");
    void (*release)(output_info *) = dlsym(RTLD_NEXT, "XRRFreeOutputInfo");
    if (!r || !want || !info || !release) return r;
    for (int i = 0; i < r->noutput; i++) {
        unsigned long id = r->outputs[i];
        output_info *o = info(display, r, id);
        if (!o) continue;
        int match = o->name && !strcmp(o->name, want);
        unsigned long crtc = o->crtc;
        release(o);
        if (!match) continue;
        first_output = id;
        to_front(r->outputs, r->noutput, id);
        to_front(r->crtcs, r->ncrtc, crtc);
        break;
    }
    return r;
}

resources *XRRGetScreenResourcesCurrent(void *display, unsigned long window) {
    resources *(*real)(void *, unsigned long) = dlsym(RTLD_NEXT, "XRRGetScreenResourcesCurrent");
    return focused_first(display, real(display, window));
}

resources *XRRGetScreenResources(void *display, unsigned long window) {
    resources *(*real)(void *, unsigned long) = dlsym(RTLD_NEXT, "XRRGetScreenResources");
    return focused_first(display, real(display, window));
}

unsigned long XRRGetOutputPrimary(void *display, unsigned long window) {
    unsigned long (*real)(void *, unsigned long) = dlsym(RTLD_NEXT, "XRRGetOutputPrimary");
    if (!first_output) {
        void (*release)(resources *) = dlsym(RTLD_NEXT, "XRRFreeScreenResources");
        resources *r = XRRGetScreenResourcesCurrent(display, window);
        if (r && release) release(r);
    }
    return first_output ? first_output : real(display, window);
}

const char *SDL_GetDisplayName(int index) {
    static char names[8][64];
    const char *(*real)(int) = dlsym(RTLD_NEXT, "SDL_GetDisplayName");
    const char *name = real(index);
    const char *open = name ? strrchr(name, '(') : NULL;
    const char *close = open ? strrchr(open, ')') : NULL;
    if (!close || close[1] || index < 0 || index >= 8) return name;
    snprintf(names[index], sizeof names[index], "%.*s", (int)(close - open - 1), open + 1);
    return names[index];
}
