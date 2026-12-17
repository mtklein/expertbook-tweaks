#define _GNU_SOURCE
#include <arpa/inet.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include <zlib.h>
#include "wlr-screencopy-unstable-v1-client-protocol.h"

#define MAX_OUTPUTS 8

struct output {
    struct wl_output *wl;
    char name[64];
};

static struct wl_shm *shm;
static struct zwlr_screencopy_manager_v1 *manager;
static struct output outputs[MAX_OUTPUTS];
static int output_count;

static struct {
    uint32_t format, width, height, stride;
    int chosen, deep, y_invert, done, failed;
    struct wl_buffer *buffer;
    uint8_t *data;
} frame;

static void out_geometry(void *d, struct wl_output *o, int32_t x, int32_t y, int32_t pw, int32_t ph, int32_t sp, const char *make, const char *model, int32_t t) {}
static void out_mode(void *d, struct wl_output *o, uint32_t f, int32_t w, int32_t h, int32_t r) {}
static void out_done(void *d, struct wl_output *o) {}
static void out_scale(void *d, struct wl_output *o, int32_t s) {}
static void out_name(void *d, struct wl_output *o, const char *name) {
    struct output *out = d;
    snprintf(out->name, sizeof out->name, "%s", name);
}
static void out_description(void *d, struct wl_output *o, const char *desc) {}
static const struct wl_output_listener output_listener = {out_geometry, out_mode, out_done, out_scale, out_name, out_description};

static void global(void *d, struct wl_registry *r, uint32_t id, const char *iface, uint32_t version) {
    if (!strcmp(iface, wl_shm_interface.name))
        shm = wl_registry_bind(r, id, &wl_shm_interface, 1);
    else if (!strcmp(iface, zwlr_screencopy_manager_v1_interface.name))
        manager = wl_registry_bind(r, id, &zwlr_screencopy_manager_v1_interface, version < 3 ? version : 3);
    else if (!strcmp(iface, wl_output_interface.name) && output_count < MAX_OUTPUTS && version >= 4) {
        struct output *out = &outputs[output_count++];
        out->wl = wl_registry_bind(r, id, &wl_output_interface, 4);
        wl_output_add_listener(out->wl, &output_listener, out);
    }
}
static void global_remove(void *d, struct wl_registry *r, uint32_t id) {}
static const struct wl_registry_listener registry_listener = {global, global_remove};

static int rank(uint32_t format) {
    switch (format) {
        case WL_SHM_FORMAT_XBGR2101010:
        case WL_SHM_FORMAT_ABGR2101010:
        case WL_SHM_FORMAT_XRGB2101010:
        case WL_SHM_FORMAT_ARGB2101010: return 2;
        case WL_SHM_FORMAT_XRGB8888:
        case WL_SHM_FORMAT_ARGB8888:
        case WL_SHM_FORMAT_XBGR8888:
        case WL_SHM_FORMAT_ABGR8888: return 1;
    }
    return 0;
}

static void f_buffer(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t format, uint32_t w, uint32_t h, uint32_t stride) {
    if (rank(format) <= frame.chosen)
        return;
    frame.chosen = rank(format);
    frame.deep   = frame.chosen == 2;
    frame.format = format;
    frame.width  = w;
    frame.height = h;
    frame.stride = stride;
}
static void f_flags(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t flags) {
    frame.y_invert = flags & ZWLR_SCREENCOPY_FRAME_V1_FLAGS_Y_INVERT;
}
static void f_ready(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t hi, uint32_t lo, uint32_t ns) {
    frame.done = 1;
}
static void f_failed(void *d, struct zwlr_screencopy_frame_v1 *f) {
    frame.done = frame.failed = 1;
}
static void f_damage(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t x, uint32_t y, uint32_t w, uint32_t h) {}
static void f_dmabuf(void *d, struct zwlr_screencopy_frame_v1 *f, uint32_t format, uint32_t w, uint32_t h) {}
static void f_buffer_done(void *d, struct zwlr_screencopy_frame_v1 *f) {
    if (!frame.chosen) {
        frame.done = frame.failed = 1;
        return;
    }
    size_t size = (size_t)frame.stride * frame.height;
    int    fd   = memfd_create("shot", MFD_CLOEXEC);
    if (fd < 0 || ftruncate(fd, size) < 0) {
        frame.done = frame.failed = 1;
        return;
    }
    frame.data = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
    frame.buffer = wl_shm_pool_create_buffer(pool, 0, frame.width, frame.height, frame.stride, frame.format);
    wl_shm_pool_destroy(pool);
    close(fd);
    zwlr_screencopy_frame_v1_copy(f, frame.buffer);
}
static const struct zwlr_screencopy_frame_v1_listener frame_listener = {f_buffer, f_flags, f_ready, f_failed, f_damage, f_dmabuf, f_buffer_done};

static int output_is_pq(const char *name) {
    FILE *p = popen("hyprctl -j monitors", "r");
    if (!p)
        return 0;
    static char text[1 << 16];
    size_t      n = fread(text, 1, sizeof text - 1, p);
    pclose(p);
    text[n] = 0;
    char key[96];
    snprintf(key, sizeof key, "\n    \"name\": \"%s\"", name);
    char *at = strstr(text, key);
    if (!at)
        return 0;
    char *end = strstr(at + 1, "\n    \"name\": \"");
    char *cm  = strstr(at, "\"colorManagementPreset\": \"hdr");
    return cm && (!end || cm < end);
}

static void chunk(FILE *out, const char *type, const uint8_t *data, uint32_t len) {
    uint32_t be  = htonl(len);
    uint32_t crc = crc32(0, (const uint8_t *)type, 4);
    if (len)
        crc = crc32(crc, data, len);
    fwrite(&be, 4, 1, out);
    fwrite(type, 4, 1, out);
    if (len)
        fwrite(data, len, 1, out);
    crc = htonl(crc);
    fwrite(&crc, 4, 1, out);
}

static int write_png(const char *path, int pq) {
    const int      bytes = frame.deep ? 6 : 3;
    const size_t   row   = 1 + (size_t)frame.width * bytes;
    uint8_t       *raw   = malloc(row * frame.height);
    const uint32_t fmt   = frame.format;
    const int      bgr   = fmt == WL_SHM_FORMAT_XBGR2101010 || fmt == WL_SHM_FORMAT_ABGR2101010 || fmt == WL_SHM_FORMAT_XBGR8888 || fmt == WL_SHM_FORMAT_ABGR8888;
    if (!raw)
        return 1;
    for (uint32_t y = 0; y < frame.height; y++) {
        const uint32_t *src = (const uint32_t *)(frame.data + (size_t)(frame.y_invert ? frame.height - 1 - y : y) * frame.stride);
        uint8_t        *dst = raw + y * row;
        *dst++              = 0;
        for (uint32_t x = 0; x < frame.width; x++) {
            const uint32_t p = src[x];
            if (frame.deep) {
                uint32_t c[3] = {p & 0x3ff, (p >> 10) & 0x3ff, (p >> 20) & 0x3ff};
                for (int i = 0; i < 3; i++) {
                    const uint32_t v = c[bgr ? i : 2 - i];
                    const uint32_t w = (v << 6) | (v >> 4);
                    *dst++           = w >> 8;
                    *dst++           = w & 0xff;
                }
            } else {
                uint32_t c[3] = {p & 0xff, (p >> 8) & 0xff, (p >> 16) & 0xff};
                for (int i = 0; i < 3; i++)
                    *dst++ = c[bgr ? i : 2 - i];
            }
        }
    }
    for (uint32_t y = frame.height - 1; y > 0; y--) {
        uint8_t *cur = raw + y * row, *up = cur - row;
        cur[0] = 2;
        for (size_t i = 1; i < row; i++)
            cur[i] -= up[i];
    }
    uLongf   packed_len = compressBound(row * frame.height);
    uint8_t *packed     = malloc(packed_len);
    if (!packed || compress2(packed, &packed_len, raw, row * frame.height, 6) != Z_OK)
        return 1;

    FILE *out = strcmp(path, "-") ? fopen(path, "wb") : stdout;
    if (!out)
        return 1;
    fwrite("\x89PNG\r\n\x1a\n", 8, 1, out);
    uint8_t  ihdr[13];
    uint32_t w = htonl(frame.width), h = htonl(frame.height);
    memcpy(ihdr, &w, 4);
    memcpy(ihdr + 4, &h, 4);
    ihdr[8]  = frame.deep ? 16 : 8;
    ihdr[9]  = 2;
    ihdr[10] = ihdr[11] = ihdr[12] = 0;
    chunk(out, "IHDR", ihdr, 13);
    if (pq) {
        const uint8_t cicp[4] = {9, 16, 0, 1};
        chunk(out, "cICP", cicp, 4);
    }
    chunk(out, "IDAT", packed, packed_len);
    chunk(out, "IEND", NULL, 0);
    return fclose(out) != 0;
}

int main(int argc, char **argv) {
    const char *want = NULL, *path = NULL;
    int         gx = 0, gy = 0, gw = 0, gh = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-o") && i + 1 < argc)
            want = argv[++i];
        else if (!strcmp(argv[i], "-g") && i + 1 < argc) {
            if (sscanf(argv[++i], "%d,%d %dx%d", &gx, &gy, &gw, &gh) != 4) {
                fprintf(stderr, "shot: region is \"x,y wxh\"\n");
                return 2;
            }
        } else if (!path)
            path = argv[i];
        else
            path = "";
    }
    if (!path || !*path) {
        fprintf(stderr, "usage: shot [-o output] [-g \"x,y wxh\"] file.png\n");
        return 2;
    }

    struct wl_display *display = wl_display_connect(NULL);
    if (!display) {
        fprintf(stderr, "shot: no Wayland display\n");
        return 1;
    }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    wl_display_roundtrip(display);
    if (!shm || !manager || !output_count) {
        fprintf(stderr, "shot: the compositor lacks wl_shm, an output or wlr-screencopy\n");
        return 1;
    }

    struct output *out = &outputs[0];
    if (want) {
        out = NULL;
        for (int i = 0; i < output_count; i++)
            if (!strcmp(outputs[i].name, want))
                out = &outputs[i];
        if (!out) {
            fprintf(stderr, "shot: no output named %s\n", want);
            return 1;
        }
    }

    struct zwlr_screencopy_frame_v1 *f = gw > 0 ? zwlr_screencopy_manager_v1_capture_output_region(manager, 0, out->wl, gx, gy, gw, gh) :
                                                  zwlr_screencopy_manager_v1_capture_output(manager, 0, out->wl);
    zwlr_screencopy_frame_v1_add_listener(f, &frame_listener, NULL);
    while (!frame.done && wl_display_dispatch(display) != -1) {}
    if (!frame.done || frame.failed) {
        fprintf(stderr, "shot: the capture failed\n");
        return 1;
    }

    const int pq = frame.deep && output_is_pq(out->name);
    if (write_png(path, pq)) {
        fprintf(stderr, "shot: could not write %s\n", path);
        return 1;
    }
    return 0;
}
