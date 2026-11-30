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

struct image {
    uint32_t width, height;
    const void *pixels;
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
static float turn[4] = {1, 0, 0, 1};

static int clock_seconds(const char *text) {
    int h = 0, m = 0, sec = 0;
    if (sscanf(text, "%d:%d:%d", &h, &m, &sec) < 2) return -1;
    return h * 3600 + m * 60 + sec;
}

static float strength(float angle) {
    const float at[] = {0, 40, 80, 120, 170}, size[] = {1, 0.6f, 0.5f, 0.5f, 0.75f};
    for (int i = 0; i < 4; i++) {
        if (angle <= at[i + 1]) return size[i] + (size[i + 1] - size[i]) * (angle - at[i]) / (at[i + 1] - at[i]);
    }
    return size[4];
}

static int mood(void) {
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
    const float bronze = 170, pink = 80, rose = 110, dull = 0.75f, muted = 0.4f, degrees = 3.14159265f / 180;
    float at = (float)now, morning[] = {(float)dawn - 2700, (float)rise, (float)rise + 1200, (float)rise + 7200};
    float evening[] = {(float)set - 4500, (float)dusk + 1200};
    float x, y;
    if (at >= morning[3] && at <= evening[0]) {
        x = 1;
        y = 0;
    } else if (at > evening[0] && at < evening[1]) {
        float k = (at - evening[0]) / (evening[1] - evening[0]);
        k = k * k * (3 - 2 * k);
        float bx = dull * cosf(bronze * degrees), by = dull * sinf(bronze * degrees);
        float cx = muted * cosf(rose * degrees), cy = muted * sinf(rose * degrees);
        x = (1 - k) * (1 - k) + 2 * k * (1 - k) * cx + k * k * bx;
        y = 2 * k * (1 - k) * cy + k * k * by;
    } else {
        float angle = bronze;
        if (at >= morning[0] && at < morning[1]) {
            angle = bronze + (pink - bronze) * (at - morning[0]) / (morning[1] - morning[0]);
        } else if (at >= morning[1] && at < morning[2]) {
            angle = pink;
        } else if (at >= morning[2] && at < morning[3]) {
            angle = pink * (1 - (at - morning[2]) / (morning[3] - morning[2]));
        }
        x = strength(angle) * cosf(angle * degrees);
        y = strength(angle) * sinf(angle * degrees);
    }
    int changed = fabsf(x - turn[0]) > 0.004f || fabsf(y - turn[1]) > 0.004f;
    if (changed) {
        turn[0] = x;
        turn[1] = y;
        turn[2] = -y;
        turn[3] = x;
    }
    return changed | (preview << 1);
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
    return 1;
}

static void draw(struct output *o) {
    if (!eglMakeCurrent(egl, o->egl, o->egl, context)) return;
    eglSwapInterval(egl, 0);
    GLuint texture;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 2);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB16F, (GLsizei)o->image.width, (GLsizei)o->image.height, 0, GL_RGB, GL_HALF_FLOAT, o->image.pixels);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glViewport(0, 0, (GLsizei)o->image.width, (GLsizei)o->image.height);
    glUseProgram(program);
    glUniform1i(glGetUniformLocation(program, "height"), (GLint)o->image.height);
    glUniform1f(glGetUniformLocation(program, "grain"), o->dimmed ? 1.0f / (1.0f - dim) : 1.0f);
    glUniformMatrix2fv(glGetUniformLocation(program, "turn"), 1, GL_FALSE, turn);
    glDrawArrays(GL_TRIANGLES, 0, 3);
    eglSwapBuffers(egl, o->egl);
    glDeleteTextures(1, &texture);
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
            eglMakeCurrent(egl, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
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
        "uniform mat2 turn;\n"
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
        "vec3 toned(vec3 c) {\n"
        "  vec3 l = oklab(c);\n"
        "  l.yz = turn * l.yz;\n"
        "  return max(from_oklab(l), 0.0); }\n"
        "void main() {\n"
        "  ivec2 at = ivec2(int(gl_FragCoord.x), height - 1 - int(gl_FragCoord.y));\n"
        "  vec3 c = clamp(texelFetch(picture, at, 0).rgb, 0.0, 1.0);\n"
        "  vec3 noise;\n"
        "  for (int i = 0; i < 3; i++) noise[i] = hash(uvec3(at, i)) - hash(uvec3(at, i + 3));\n"
        "  vec3 out_signal = signal(toned(linear(c)) * white) + noise * grain / 1023.0;\n"
        "  colour = vec4(encoded(light(max(out_signal, 0.0)) / white), 1.0);\n"
        "}\n"));
    glLinkProgram(program);
    GLint linked = 0;
    glGetProgramiv(program, GL_LINK_STATUS, &linked);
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
    int previewing = mood() >> 1;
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
        int woke = poll(fds, events >= 0 ? 2 : 1, previewing ? 1000 : 20000);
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
        int turned = mood();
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
