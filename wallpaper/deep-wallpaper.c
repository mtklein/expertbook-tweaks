#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <fcntl.h>
#include <math.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>
#include <wayland-egl.h>
#include "viewporter-client-protocol.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"
#include "sky.h"

struct image {
    uint32_t width, height;
    const void *pixels;
    float shade[6];
};

struct output {
    struct wl_output *wl;
    uint32_t name;
    char label[64];
    struct image image;
    struct wl_surface *surface;
    struct zwlr_layer_surface_v1 *layer;
    struct wp_viewport *viewport;
    struct wl_egl_window *window;
    EGLSurface egl;
    int drawn;
    int dimmed;
    GLuint texture;
    struct output *next;
};

static struct wl_display *display;
static struct wl_compositor *compositor;
static struct zwlr_layer_shell_v1 *shell;
static struct wp_viewporter *viewporter;
static struct output *outputs;
static EGLDisplay egl;
static EGLConfig config;
static EGLContext context;
static GLuint program;
static const char *folder;
static float dim = 0.6f;
static float sky[ROWS][3];
static float cover, side, fringe, lit[3], high[3], shadow[3];
static double shift[2];
static int rest = 20000;

static int clock_seconds(const char *text) {
    int h = 0, m = 0, sec = 0;
    if (sscanf(text, "%d:%d:%d", &h, &m, &sec) < 2) return -1;
    return h * 3600 + m * 60 + sec;
}

static float sun_height(float now, float dawn, float rise, float set, float dusk) {
    const float day = 2 * 3.14159265f / 86400, degrees = 3.14159265f / 180;
    float noon = (rise + set) / 2, edge = cosf((set - rise) / 2 * day), dark = cosf((dusk - dawn) / 2 * day);
    float low = sinf(-6 * degrees), level = sinf(-0.833f * degrees);
    float swing = (level - low) / (edge - dark);
    float height = level + swing * (cosf((now - noon) * day) - edge);
    return asinf(fmaxf(-1, fminf(1, height))) / degrees;
}

static void clouds(float sun) {
    static const float at[] = {-12, -7, -4, -3.4f, -2.9f, -2.5f, -1.9f, -0.8f, 1.2f, 4, 10};
    static const float bright[][3] = {{0.27f, 0.008f, -0.07f}, {0.37f, 0.010f, -0.055f}, {0.62f, 0.012f, -0.035f}, {0.70f, 0.035f, -0.015f},
                                      {0.78f, 0.095f, 0.035f}, {0.80f, 0.080f, 0.035f}, {0.82f, 0.026f, 0.018f}, {0.71f, 0.016f, -0.022f}, {0.88f, 0.032f, 0.068f},
                                      {0.92f, 0.004f, 0.024f}, {0.94f, 0, 0.005f}};
    static const float dark[][3] = {{0.20f, 0.004f, -0.07f}, {0.28f, 0.004f, -0.06f}, {0.52f, 0.002f, -0.045f}, {0.58f, 0.002f, -0.042f},
                                    {0.61f, 0.004f, -0.042f}, {0.63f, 0.006f, -0.040f}, {0.67f, 0.006f, -0.034f}, {0.57f, 0.020f, -0.046f}, {0.71f, 0.012f, -0.012f},
                                    {0.73f, 0, -0.020f}, {0.74f, -0.002f, -0.018f}};
    static struct timespec last;
    for (int late = 0; late < 2; late++) {
        float seen = late ? sun - 0.7f * fmaxf(0, fminf(1, fminf((sun + 4) / 1.4f, (-0.8f - sun) / 1.1f))) : sun;
        int i = 0;
        while (i < 9 && seen > at[i + 1]) i++;
        float k = fmaxf(0, fminf(1, (seen - at[i]) / (at[i + 1] - at[i])));
        for (int c = 0; c < 3; c++) {
            (late ? high : lit)[c] = bright[i][c] + (bright[i + 1][c] - bright[i][c]) * k;
            if (!late) shadow[c] = dark[i][c] + (dark[i + 1][c] - dark[i][c]) * k;
        }
    }
    fringe = fmaxf(0, fminf(1, fminf((sun + 1.9f) / 1.1f, (1.5f - sun) / 1.5f)));
    side = fmaxf(-1, fminf(1, (sun - 5) / 5));
    float percent = 0, mph = 0, from = 0;
    char path[512];
    const char *home = getenv("HOME"), *runtime = getenv("XDG_RUNTIME_DIR");
    snprintf(path, sizeof path, "%s/wallpaper-weather", runtime ? runtime : "/tmp");
    FILE *f = fopen(path, "r");
    if (!f) {
        snprintf(path, sizeof path, "%s/.local/state/sky-weather", home ? home : "");
        f = fopen(path, "r");
    }
    if (f) {
        if (fscanf(f, "%f %f %f", &percent, &mph, &from) != 3) percent = mph = from = 0;
        fclose(f);
    }
    cover = fmaxf(0, fminf(1, percent / 100));
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    double passed = last.tv_sec ? (double)(t.tv_sec - last.tv_sec) + (double)(t.tv_nsec - last.tv_nsec) / 1e9 : 0;
    int pace = cover > 0 && mph > 0 ? (int)fmaxf(1000, fminf(20000, 25000 / mph)) : 20000;
    rest = pace - (int)(passed * 1000);
    if (last.tv_sec && rest > 0) return;
    rest = pace;
    last = t;
    if (passed > 60) passed = 60;
    const float facing = 22.5f;
    float angle = (from + 180 - facing) * 3.14159265f / 180;
    shift[0] -= sinf(angle) * mph * 0.00005 * passed;
    shift[1] -= cosf(angle) * mph * 0.00005 * passed;
}

static int look_up(void) {
    int dawn = 6 * 3600 + 30 * 60, rise = 7 * 3600, set = 18 * 3600, dusk = 18 * 3600 + 30 * 60;
    char path[512], a[16], b[16], c[16], d[16];
    const char *home = getenv("HOME"), *runtime = getenv("XDG_RUNTIME_DIR");
    snprintf(path, sizeof path, "%s/.local/state/sun-times", home ? home : "");
    FILE *f = fopen(path, "r");
    if (f) {
        if (fscanf(f, "%15s %15s %15s %15s", a, b, c, d) == 4 && clock_seconds(a) >= 0 && clock_seconds(b) > clock_seconds(a) &&
            clock_seconds(c) > clock_seconds(b) && clock_seconds(d) > clock_seconds(c)) {
            dawn = clock_seconds(a);
            rise = clock_seconds(b);
            set = clock_seconds(c);
            dusk = clock_seconds(d);
        }
        fclose(f);
    }
    time_t t = time(NULL);
    struct tm local;
    tzset();
    localtime_r(&t, &local);
    int now = local.tm_hour * 3600 + local.tm_min * 60 + local.tm_sec, preview = 0;
    snprintf(path, sizeof path, "%s/wallpaper-clock", runtime ? runtime : "/tmp");
    f = fopen(path, "r");
    if (f) {
        if (fscanf(f, "%15s", a) == 1 && clock_seconds(a) >= 0) {
            now = clock_seconds(a);
            preview = 1;
        }
        fclose(f);
    }
    float sun = sun_height((float)now, (float)dawn, (float)rise, (float)set, (float)dusk);
    double was[2] = {shift[0], shift[1]};
    float before = cover;
    clouds(sun);
    int i = 0, changed = cover != before || (cover > 0 && (was[0] != shift[0] || was[1] != shift[1]));
    while (i < SUNS - 2 && sun > sun_at[i + 1]) i++;
    float k = fmaxf(0, fminf(1, (sun - sun_at[i]) / (sun_at[i + 1] - sun_at[i])));
    float next[ROWS][3];
    for (int r = 0; r < ROWS; r++) {
        for (int c = 0; c < 3; c++) {
            next[r][c] = sky_at[i][r][c] + (sky_at[i + 1][r][c] - sky_at[i][r][c]) * k;
            changed |= fabsf(next[r][c] - sky[r][c]) > 0.001f;
        }
    }
    if (changed) memcpy(sky, next, sizeof sky);
    return changed | (preview << 1);
}

static float half(uint16_t h) {
    int power = h >> 10 & 31;
    float v = power ? ldexpf((float)(1024 + (h & 1023)), power - 25) : ldexpf((float)(h & 1023), -24);
    return h & 32768 ? -v : v;
}

static void fit_shade(struct image *image) {
    double m[6][7] = {{0}};
    for (uint32_t y = 4; y < image->height; y += 8) {
        for (uint32_t x = 4; x < image->width; x += 8) {
            const uint16_t *p = (const uint16_t *)image->pixels + ((size_t)y * image->width + x) * 3;
            float c[3];
            for (int i = 0; i < 3; i++) {
                float v = fmaxf(0, fminf(1, half(p[i])));
                c[i] = v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f);
            }
            float l = 0.2104542553f * cbrtf(0.4122214708f * c[0] + 0.5363325363f * c[1] + 0.0514459929f * c[2]) +
                      0.7936177850f * cbrtf(0.2119034982f * c[0] + 0.6806995451f * c[1] + 0.1073969566f * c[2]) -
                      0.0040720468f * cbrtf(0.0883024619f * c[0] + 0.2817188376f * c[1] + 0.6299787005f * c[2]);
            double u = 2.0 * (x + 0.5) / image->width - 1, v = 2.0 * (y + 0.5) / image->height - 1;
            double row[7] = {1, u, v, u * u, u * v, v * v, l};
            for (int i = 0; i < 6; i++) for (int j = 0; j < 7; j++) m[i][j] += row[i] * row[j];
        }
    }
    for (int i = 0; i < 6; i++) {
        for (int r = 0; r < 6; r++) {
            if (r == i) continue;
            double f = m[r][i] / m[i][i];
            for (int j = i; j < 7; j++) m[r][j] -= f * m[i][j];
        }
    }
    for (int i = 0; i < 6; i++) image->shade[i] = (float)(m[i][6] / m[i][i]);
}

static int load(const char *file, struct image *image) {
    char path[512];
    snprintf(path, sizeof path, "%s/%s", folder, file);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    struct stat st;
    uint32_t head[3];
    if (fstat(fd, &st) < 0 || read(fd, head, sizeof head) != sizeof head || memcmp(head, "F16\n", 4)) {
        close(fd);
        return 0;
    }
    size_t need = sizeof head + (size_t)head[1] * head[2] * 6;
    if ((size_t)st.st_size < need) {
        close(fd);
        return 0;
    }
    void *map = mmap(NULL, need, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) return 0;
    image->width = head[1];
    image->height = head[2];
    image->pixels = (const char *)map + sizeof head;
    fit_shade(image);
    return 1;
}

static void draw(struct output *o) {
    if (!eglMakeCurrent(egl, o->egl, o->egl, context)) return;
    eglSwapInterval(egl, 0);
    if (!o->texture) {
        glGenTextures(1, &o->texture);
        glBindTexture(GL_TEXTURE_2D, o->texture);
        glPixelStorei(GL_UNPACK_ALIGNMENT, 2);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB16F, (GLsizei)o->image.width, (GLsizei)o->image.height, 0, GL_RGB, GL_HALF_FLOAT, o->image.pixels);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    }
    glBindTexture(GL_TEXTURE_2D, o->texture);
    glViewport(0, 0, (GLsizei)o->image.width, (GLsizei)o->image.height);
    glUseProgram(program);
    glUniform1i(glGetUniformLocation(program, "height"), (GLint)o->image.height);
    glUniform1f(glGetUniformLocation(program, "grain"), o->dimmed ? 1.0f / (1.0f - dim) : 1.0f);
    glUniform3fv(glGetUniformLocation(program, "sky"), ROWS, sky[0]);
    glUniform1fv(glGetUniformLocation(program, "shade"), 6, o->image.shade);
    glUniform1f(glGetUniformLocation(program, "cover"), cover);
    glUniform1f(glGetUniformLocation(program, "side"), side);
    glUniform1f(glGetUniformLocation(program, "fringe"), fringe);
    glUniform2f(glGetUniformLocation(program, "shift"), (float)shift[0], (float)shift[1]);
    glUniform3fv(glGetUniformLocation(program, "lit"), 1, lit);
    glUniform3fv(glGetUniformLocation(program, "high"), 1, high);
    glUniform3fv(glGetUniformLocation(program, "shadow"), 1, shadow);
    glDrawArrays(GL_TRIANGLES, 0, 3);
    eglSwapBuffers(egl, o->egl);
    o->drawn = 1;
}

static void configure(void *data, struct zwlr_layer_surface_v1 *layer, uint32_t serial, uint32_t width, uint32_t height) {
    struct output *o = data;
    zwlr_layer_surface_v1_ack_configure(layer, serial);
    if (!width || !height) return;
    wp_viewport_set_destination(o->viewport, (int32_t)width, (int32_t)height);
    if (!o->window) {
        o->window = wl_egl_window_create(o->surface, (int)o->image.width, (int)o->image.height);
        o->egl = eglCreatePlatformWindowSurface(egl, config, o->window, NULL);
    }
    if (o->egl != EGL_NO_SURFACE && !o->drawn) draw(o);
    else wl_surface_commit(o->surface);
}

static void closed(void *data, struct zwlr_layer_surface_v1 *layer) {
    (void)data; (void)layer;
}
static const struct zwlr_layer_surface_v1_listener layer_listener = {.configure = configure, .closed = closed};

static void start(struct output *o) {
    if (o->surface || !compositor || !shell || !viewporter || !o->label[0]) return;
    if (!load(strncmp(o->label, "eDP", 3) ? "wallpaper-second.f16" : "wallpaper.f16", &o->image)) return;
    o->surface = wl_compositor_create_surface(compositor);
    struct wl_region *all = wl_compositor_create_region(compositor);
    wl_region_add(all, 0, 0, INT32_MAX, INT32_MAX);
    wl_surface_set_opaque_region(o->surface, all);
    wl_region_destroy(all);
    struct wl_region *none = wl_compositor_create_region(compositor);
    wl_surface_set_input_region(o->surface, none);
    wl_region_destroy(none);
    o->viewport = wp_viewporter_get_viewport(viewporter, o->surface);
    o->layer = zwlr_layer_shell_v1_get_layer_surface(shell, o->surface, o->wl, ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM, "deep-wallpaper");
    zwlr_layer_surface_v1_set_anchor(o->layer, 15);
    zwlr_layer_surface_v1_set_exclusive_zone(o->layer, -1);
    zwlr_layer_surface_v1_add_listener(o->layer, &layer_listener, o);
    wl_surface_commit(o->surface);
}

static void geometry(void *data, struct wl_output *wl, int32_t x, int32_t y, int32_t w, int32_t h, int32_t subpixel,
                     const char *make, const char *model, int32_t transform) {
    (void)data; (void)wl; (void)x; (void)y; (void)w; (void)h; (void)subpixel; (void)make; (void)model; (void)transform;
}
static void mode(void *data, struct wl_output *wl, uint32_t flags, int32_t w, int32_t h, int32_t refresh) {
    (void)data; (void)wl; (void)flags; (void)w; (void)h; (void)refresh;
}
static void done(void *data, struct wl_output *wl) {
    (void)wl;
    start(data);
}
static void scale(void *data, struct wl_output *wl, int32_t factor) {
    (void)data; (void)wl; (void)factor;
}
static void named(void *data, struct wl_output *wl, const char *text) {
    (void)wl;
    struct output *o = data;
    snprintf(o->label, sizeof o->label, "%s", text);
}
static void described(void *data, struct wl_output *wl, const char *text) {
    (void)data; (void)wl; (void)text;
}
static const struct wl_output_listener output_listener = {
    .geometry = geometry, .mode = mode, .done = done, .scale = scale, .name = named, .description = described,
};

static void global(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    (void)data;
    if (!strcmp(interface, wl_compositor_interface.name)) {
        compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 4);
    } else if (!strcmp(interface, zwlr_layer_shell_v1_interface.name)) {
        shell = wl_registry_bind(registry, name, &zwlr_layer_shell_v1_interface, 1);
    } else if (!strcmp(interface, wp_viewporter_interface.name)) {
        viewporter = wl_registry_bind(registry, name, &wp_viewporter_interface, 1);
    } else if (!strcmp(interface, wl_output_interface.name) && version >= 4) {
        struct output *o = calloc(1, sizeof *o);
        o->wl = wl_registry_bind(registry, name, &wl_output_interface, 4);
        o->name = name;
        o->egl = EGL_NO_SURFACE;
        o->next = outputs;
        outputs = o;
        wl_output_add_listener(o->wl, &output_listener, o);
    }
}

static void global_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data; (void)registry;
    for (struct output **p = &outputs; *p; p = &(*p)->next) {
        struct output *o = *p;
        if (o->name != name) continue;
        *p = o->next;
        if (o->egl != EGL_NO_SURFACE) {
            eglMakeCurrent(egl, EGL_NO_SURFACE, EGL_NO_SURFACE, context);
            glDeleteTextures(1, &o->texture);
            eglDestroySurface(egl, o->egl);
        }
        if (o->window) wl_egl_window_destroy(o->window);
        if (o->layer) zwlr_layer_surface_v1_destroy(o->layer);
        if (o->viewport) wp_viewport_destroy(o->viewport);
        if (o->surface) wl_surface_destroy(o->surface);
        wl_output_destroy(o->wl);
        free(o);
        break;
    }
}
static const struct wl_registry_listener registry_listener = {.global = global, .global_remove = global_remove};

static GLuint compile(GLenum kind, const char *source) {
    GLuint shader = glCreateShader(kind);
    glShaderSource(shader, 1, &source, NULL);
    glCompileShader(shader);
    return shader;
}

static int graphics(void) {
    egl = eglGetPlatformDisplay(EGL_PLATFORM_WAYLAND_KHR, display, NULL);
    if (egl == EGL_NO_DISPLAY || !eglInitialize(egl, NULL, NULL)) return 0;
    eglBindAPI(EGL_OPENGL_ES_API);
    const EGLint wanted[] = {
        EGL_SURFACE_TYPE, EGL_WINDOW_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
        EGL_COLOR_COMPONENT_TYPE_EXT, EGL_COLOR_COMPONENT_TYPE_FLOAT_EXT,
        EGL_RED_SIZE, 16, EGL_GREEN_SIZE, 16, EGL_BLUE_SIZE, 16, EGL_NONE,
    };
    EGLint count = 0;
    if (!eglChooseConfig(egl, wanted, &config, 1, &count) || count < 1) return 0;
    const EGLint version[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_NONE};
    context = eglCreateContext(egl, config, EGL_NO_CONTEXT, version);
    if (context == EGL_NO_CONTEXT) return 0;
    eglMakeCurrent(egl, EGL_NO_SURFACE, EGL_NO_SURFACE, context);
    program = glCreateProgram();
    glAttachShader(program, compile(GL_VERTEX_SHADER,
        "#version 300 es\n"
        "void main() { gl_Position = vec4(float(gl_VertexID % 2) * 4.0 - 1.0, float(gl_VertexID / 2) * 4.0 - 1.0, 0.0, 1.0); }\n"));
    glAttachShader(program, compile(GL_FRAGMENT_SHADER,
        "#version 300 es\n"
        "precision highp float;\n"
        "uniform highp sampler2D picture;\n"
        "uniform int height;\n"
        "uniform float grain;\n"
        "uniform vec3 sky[16];\n"
        "uniform float shade[6];\n"
        "uniform float cover, side, fringe;\n"
        "uniform vec2 shift;\n"
        "uniform vec3 lit, high, shadow;\n"
        "out vec4 colour;\n"
        "const float white = 150.0 / 10000.0;\n"
        "vec3 linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c)); }\n"
        "vec3 encoded(vec3 c) { return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c)); }\n"
        "vec3 signal(vec3 y) { vec3 p = pow(y, vec3(0.1593017578125)); return pow((0.8359375 + 18.8515625 * p) / (1.0 + 18.6875 * p), vec3(78.84375)); }\n"
        "vec3 light(vec3 e) { vec3 p = pow(e, vec3(1.0 / 78.84375)); return pow(max(p - 0.8359375, 0.0) / (18.8515625 - 18.6875 * p), vec3(1.0 / 0.1593017578125)); }\n"
        "float hash(uvec3 v) { v = v * 1664525u + 1013904223u; v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; v ^= v >> 16u;\n"
        "  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; return float(v.x >> 8u) / 16777216.0; }\n"
        "vec3 oklab(vec3 c) {\n"
        "  vec3 lms = mat3(0.4122214708, 0.2119034982, 0.0883024619, 0.5363325363, 0.6806995451, 0.2817188376, 0.0514459929, 0.1073969566, 0.6299787005) * c;\n"
        "  lms = pow(max(lms, 0.0), vec3(1.0 / 3.0));\n"
        "  return mat3(0.2104542553, 1.9779984951, 0.0259040371, 0.7936177850, -2.4285922050, 0.7827717662, -0.0040720468, 0.4505937099, -0.8086757660) * lms; }\n"
        "vec3 from_oklab(vec3 l) {\n"
        "  vec3 lms = mat3(1.0, 1.0, 1.0, 0.3963377774, -0.1055613458, -0.0894841775, 0.2158037573, -0.0638541728, -1.2914855480) * l;\n"
        "  lms = lms * lms * lms;\n"
        "  return mat3(4.0767416621, -1.2684380046, -0.0041960863, -3.3077115913, 2.6097574011, -0.7034186147, 0.2309699292, -0.3413193965, 1.7076147010) * lms; }\n"
        "vec3 above(float y) {\n"
        "  float p = clamp(y, 0.0, 1.0) * 15.0; int i = min(int(p), 14); float t = p - float(i);\n"
        "  vec3 a = sky[max(i - 1, 0)], b = sky[i], c = sky[i + 1], d = sky[min(i + 2, 15)];\n"
        "  return b + 0.5 * t * (c - a + t * (2.0 * a - 5.0 * b + 4.0 * c - d + t * (3.0 * (b - c) + d - a))); }\n"
        "float lump(vec2 p) {\n"
        "  vec2 f = floor(p), t = p - f; ivec2 i = ivec2(f); t = t * t * t * (t * (t * 6.0 - 15.0) + 10.0);\n"
        "  float a = hash(uvec3(i, 7)), b = hash(uvec3(i + ivec2(1, 0), 7)), c = hash(uvec3(i + ivec2(0, 1), 7)), d = hash(uvec3(i + 1, 7));\n"
        "  return mix(mix(a, b, t.x), mix(c, d, t.x), t.y); }\n"
        "float cloud(vec2 p, float y) {\n"
        "  p += 0.7 * vec2(lump(p * 0.6 + 31.0), lump(p * 0.6 + 77.0));\n"
        "  float sum = 0.0, size = 0.5;\n"
        "  for (int i = 0; i < 5; i++) { sum += size * lump(p); p = mat2(1.6, 1.2, -1.2, 1.6) * p + 17.0; size *= 0.5; }\n"
        "  float edge = mix(0.72, 0.18, sqrt(cover)) + 0.16 * (1.0 - cover) * (y - 0.3);\n"
        "  return smoothstep(edge, edge + 0.30, sum); }\n"
        "vec2 overhead(float x, float y) {\n"
        "  float far = 1.0 / tan(radians(7.0 + 43.0 * pow(clamp(y, 0.0, 1.0), 1.4)));\n"
        "  return vec2(x * (0.6 + 0.4 * far) * 1.3, far * 1.5) + shift; }\n"
        "vec3 clouded(vec3 above, float x, float y) {\n"
        "  if (cover <= 0.0) return above;\n"
        "  float sheet = smoothstep(0.55, 1.0, cover);\n"
        "  above = mix(above, vec3(mix(above.x, shadow.x, 0.5), above.yz * 0.3), 0.8 * sheet);\n"
        "  float here = cloud(overhead(x, y), y), below = cloud(overhead(x, y - 0.035), y), over = cloud(overhead(x, y + 0.035), y);\n"
        "  float glow = clamp(0.5 + 1.6 * mix(here - below, here - over, 0.5 + 0.5 * side), 0.0, 1.0);\n"
        "  glow *= 1.0 - 0.75 * smoothstep(0.55, 1.0, here) * smoothstep(-1.0, -0.2, side) * (1.0 - 0.5 * max(side, 0.0));\n"
        "  glow = mix(glow, 0.35, 0.8 * sheet);\n"
        "  float thick = here * mix(0.72, 0.6, sheet) * smoothstep(-0.02, 0.16, y);\n"
        "  vec3 under = mix(lit, high, smoothstep(0.3, 0.75, y)), base = shadow;\n"
        "  float low = fringe * (1.0 - smoothstep(0.08, 0.22, y));\n"
        "  under = mix(under, vec3(0.80, 0.080, 0.025), low);\n"
        "  base = mix(base, vec3(0.68, 0.055, -0.010), 0.6 * low);\n"
        "  return mix(above, mix(base, under, glow), thick); }\n"
        "vec3 toned(vec3 c, vec2 at) {\n"
        "  float arcs = oklab(c).x - (shade[0] + shade[1] * at.x + shade[2] * at.y + shade[3] * at.x * at.x + shade[4] * at.x * at.y + shade[5] * at.y * at.y);\n"
        "  return max(from_oklab(clouded(above(0.5 - 0.5 * at.y), at.x, 0.5 - 0.5 * at.y) * (1.0 + arcs)), 0.0); }\n"
        "void main() {\n"
        "  ivec2 at = ivec2(int(gl_FragCoord.x), height - 1 - int(gl_FragCoord.y));\n"
        "  vec3 c = clamp(texelFetch(picture, at, 0).rgb, 0.0, 1.0);\n"
        "  vec3 noise;\n"
        "  for (int i = 0; i < 3; i++) noise[i] = hash(uvec3(at, i)) - hash(uvec3(at, i + 3));\n"
        "  vec3 out_signal = signal(toned(linear(c), 2.0 * (vec2(at) + 0.5) / vec2(textureSize(picture, 0)) - 1.0) * white) + noise * grain / 1023.0;\n"
        "  colour = vec4(encoded(light(max(out_signal, 0.0)) / white), 1.0);\n"
        "}\n"));
    glLinkProgram(program);
    GLint linked = 0;
    glGetProgramiv(program, GL_LINK_STATUS, &linked);
    if (!linked) {
        char log[2048];
        GLuint parts[2];
        glGetAttachedShaders(program, 2, NULL, parts);
        glGetShaderInfoLog(parts[1], sizeof log, NULL, log);
        fprintf(stderr, "shader: %s\n", log);
    }
    return linked;
}

int main(int argc, char **argv) {
    folder = argc > 1 ? argv[1] : "/usr/local/share/expertbook-tweaks";
    display = wl_display_connect(NULL);
    if (!display) { fprintf(stderr, "no Wayland display\n"); return 1; }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !shell || !viewporter) { fprintf(stderr, "compositor lacks layer shell or viewporter\n"); return 1; }
    if (!graphics()) { fprintf(stderr, "no floating-point EGL surface available\n"); return 1; }
    if (argc > 2) dim = strtof(argv[2], NULL);
    int previewing = look_up() >> 1;
    for (struct output *o = outputs; o; o = o->next) start(o);
    wl_display_roundtrip(display);
    wl_display_roundtrip(display);
    FILE *state = dim > 0 && dim < 1 ? popen("hyprctl monitors", "r") : NULL;
    if (state) {
        char line[512], name[64] = "";
        while (fgets(line, sizeof line, state)) {
            if (sscanf(line, "Monitor %63s", name) == 1) continue;
            char *special = strstr(line, "special workspace:");
            if (!special) continue;
            int shown = strstr(special, "(special:") != NULL;
            for (struct output *o = outputs; o; o = o->next) {
                if (!strcmp(o->label, name) && o->dimmed != shown) {
                    o->dimmed = shown;
                    if (o->egl != EGL_NO_SURFACE) draw(o);
                }
            }
        }
        pclose(state);
    }
    int events = -1;
    const char *runtime = getenv("XDG_RUNTIME_DIR"), *instance = getenv("HYPRLAND_INSTANCE_SIGNATURE");
    if (runtime && instance && dim > 0 && dim < 1) {
        struct sockaddr_un address = {.sun_family = AF_UNIX};
        snprintf(address.sun_path, sizeof address.sun_path, "%s/hypr/%s/.socket2.sock", runtime, instance);
        events = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        if (events >= 0 && connect(events, (struct sockaddr *)&address, sizeof address) < 0) {
            close(events);
            events = -1;
        }
    }
    char pending[4096];
    size_t held = 0;
    for (;;) {
        while (wl_display_prepare_read(display) != 0) wl_display_dispatch_pending(display);
        wl_display_flush(display);
        struct pollfd fds[2] = {{.fd = wl_display_get_fd(display), .events = POLLIN}, {.fd = events, .events = POLLIN}};
        int woke = poll(fds, events >= 0 ? 2 : 1, previewing && rest > 1000 ? 1000 : rest);
        if (woke < 0) {
            wl_display_cancel_read(display);
            continue;
        }
        if (fds[0].revents & POLLIN) {
            if (wl_display_read_events(display) < 0) return 1;
        } else {
            wl_display_cancel_read(display);
        }
        if (fds[0].revents & (POLLERR | POLLHUP)) return 1;
        if (wl_display_dispatch_pending(display) < 0) return 1;
        int turned = look_up();
        previewing = turned >> 1;
        if (turned & 1) {
            for (struct output *o = outputs; o; o = o->next) {
                if (o->egl != EGL_NO_SURFACE && o->drawn) draw(o);
            }
        }
        if (events >= 0 && (fds[1].revents & (POLLIN | POLLHUP))) {
            ssize_t got = read(events, pending + held, sizeof pending - 1 - held);
            if (got <= 0) {
                close(events);
                events = -1;
                continue;
            }
            held += (size_t)got;
            pending[held] = 0;
            char *line = pending, *end;
            while ((end = strchr(line, '\n'))) {
                *end = 0;
                if (!strncmp(line, "activespecial>>", 15)) {
                    char *comma = strrchr(line, ',');
                    if (comma) {
                        int shown = comma > line + 15;
                        for (struct output *o = outputs; o; o = o->next) {
                            if (!strcmp(o->label, comma + 1) && o->dimmed != shown && o->egl != EGL_NO_SURFACE) {
                                o->dimmed = shown;
                                draw(o);
                            }
                        }
                    }
                }
                line = end + 1;
            }
            held = strlen(line);
            memmove(pending, line, held);
            if (held >= sizeof pending - 1) held = 0;
        }
    }
}
