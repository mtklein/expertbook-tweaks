#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <limits.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>
#include <wayland-egl.h>
#include "viewporter-client-protocol.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"
#include "sky.h"
static float haze = 0.1f, sun_bearing = 180, cloud_light[4][3];
#include "heavens.h"
#include "appearance.h"

struct output {
    struct wl_output *wl;
    uint32_t name;
    char label[64];
    char model[128];
    int32_t width, height;
    int32_t mode[2];
    int32_t x, y, wide, tall;
    int turned;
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
static float frame[4] = {0, 0, 1.6f, 1}, frame_aspect = 1.6f;
static int relaid, replace;
static EGLDisplay egl;
static EGLConfig config;
static EGLContext context;
static GLuint program, dots, disc, glow, tint, canvas, easel;
static int32_t canvas_size[2];
static char trim_path[PATH_MAX];
static float dim = 0.6f;
static float sky[ROWS][3];
static const float WINDOW = 45;
static float cover, puff, wet, snow, side, fringe, lit[3], high[3], shadow[3], cast[3];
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


static void place(const float *at, int count, float x, int *i, float *k) {
    *i = 0;
    while (*i < count - 2 && x > at[*i + 1]) (*i)++;
    *k = fmaxf(0, fminf(1, (x - at[*i]) / (at[*i + 1] - at[*i])));
}

static int room_light(float *lux, float *x, float *y) {
    char path[256], name[32];
    for (int d = 0; d < 8; d++) {
        snprintf(path, sizeof path, "/sys/bus/iio/devices/iio:device%d/name", d);
        FILE *f = fopen(path, "r");
        if (!f) continue;
        int als = fscanf(f, "%31s", name) == 1 && !strcmp(name, "als");
        fclose(f);
        if (!als) continue;
        static const char *parts[] = {"in_illuminance", "in_chromaticity_x", "in_chromaticity_y"};
        float *into[] = {lux, x, y};
        for (int i = 0; i < 3; i++) {
            float raw = 0, scale = 1;
            snprintf(path, sizeof path, "/sys/bus/iio/devices/iio:device%d/%s_raw", d, parts[i]);
            f = fopen(path, "r");
            if (!f || fscanf(f, "%f", &raw) != 1) { if (f) fclose(f); return 0; }
            fclose(f);
            snprintf(path, sizeof path, "/sys/bus/iio/devices/iio:device%d/%s_scale", d, parts[i]);
            f = fopen(path, "r");
            if (f) { if (fscanf(f, "%f", &scale) != 1) scale = 1; fclose(f); }
            *into[i] = raw * scale;
        }
        return *x > 0.2f && *x < 0.6f && *y > 0.2f && *y < 0.6f;
    }
    return 0;
}

static pthread_mutex_t room_lock = PTHREAD_MUTEX_INITIALIZER;
static float room[3];
static int room_known;

static void *room_watch(void *unused) {
    for (;;) {
        float lux, x, y;
        int ok = room_light(&lux, &x, &y);
        pthread_mutex_lock(&room_lock);
        room_known = ok;
        if (ok) { room[0] = lux; room[1] = x; room[2] = y; }
        pthread_mutex_unlock(&room_lock);
        sleep(2);
    }
    return unused;
}

static int room_now(float *lux, float *x, float *y) {
    static int started;
    if (!started) {
        pthread_t thread;
        started = !pthread_create(&thread, NULL, room_watch, NULL);
    }
    pthread_mutex_lock(&room_lock);
    int ok = room_known;
    *lux = room[0];
    *x = room[1];
    *y = room[2];
    pthread_mutex_unlock(&room_lock);
    return ok;
}

static void clouds(float sun) {
    static struct timespec last;
    float hazes[HAZES];
    for (int j = 0; j < HAZES; j++) hazes[j] = logf(haze_at[j]);
    int h, i;
    float hk, k;
    place(hazes, HAZES, logf(fmaxf(haze, 0.001f)), &h, &hk);
    place(sun_at, SUNS, sun, &i, &k);
    static const float moonlit[3] = {0.0283f, 0.0287f, 0.0262f};
    for (int w = 0; w < 4; w++)
        for (int c = 0; c < 3; c++) {
            float a = cloud_at[h][i][w][c] + (cloud_at[h][i + 1][w][c] - cloud_at[h][i][w][c]) * k;
            float b = cloud_at[h + 1][i][w][c] + (cloud_at[h + 1][i + 1][w][c] - cloud_at[h + 1][i][w][c]) * k;
            cloud_light[w][c] = powf(10, a + (b - a) * hk) + moonlit[c] * moon.light * (w < 2 ? 1.0f : w == 2 ? 0.1f : 0.3f);
        }
    fringe = 0;
    side = fmaxf(-1, fminf(1, (sun - 5) / 5));
    float percent = 0, mph = 0, from = 0, heaped = 0, rain = 0, flakes = 0, dust = 100;
    char path[512];
    const char *home = getenv("HOME"), *runtime = getenv("XDG_RUNTIME_DIR");
    snprintf(path, sizeof path, "%s/wallpaper-weather", runtime ? runtime : "/tmp");
    FILE *f = fopen(path, "r");
    if (!f) {
        snprintf(path, sizeof path, "%s/.local/state/sky-weather", home ? home : "");
        f = fopen(path, "r");
    }
    if (f) {
        if (fscanf(f, "%f %f %f %f %f %f %f", &percent, &mph, &from, &heaped, &rain, &flakes, &dust) < 3) percent = mph = from = 0;
        fclose(f);
    }
    cover = fmaxf(0, fminf(1, percent / 100));
    puff = fmaxf(0, fminf(1, heaped / 100));
    wet = fmaxf(0, fminf(1, rain / 100));
    snow = fmaxf(0, fminf(1, flakes / 100));
    haze = fmaxf(0.001f, dust / 1000);
    cover *= 1 - dark;
    haze = expf(logf(haze) + dark * (logf(haze_at[0]) - logf(haze)));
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
        int year, month, date, given = fscanf(f, "%15s %d-%d-%d", a, &year, &month, &date);
        if (given >= 1 && clock_seconds(a) >= 0) {
            now = clock_seconds(a);
            preview = 1;
            struct tm then = local;
            if (given == 4) {
                then.tm_year = year - 1900;
                then.tm_mon = month - 1;
                then.tm_mday = date;
            }
            then.tm_hour = now / 3600;
            then.tm_min = now / 60 % 60;
            then.tm_sec = now % 60;
            then.tm_isdst = -1;
            t = mktime(&then);
        }
        fclose(f);
    }
    float sun = sun_height((float)now, (float)dawn, (float)rise, (float)set, (float)dusk);
    static time_t placed;
    int moved = 0;
    if (replace) {
        replace = 0;
        placed = 0;
        moved = 1;
    }
    snprintf(path, sizeof path, "%s/.local/state/stargaze", home ? home : "");
    float darkness = access(path, F_OK) == 0 ? fmaxf(0, fminf(1, (-6 - sun) / 6)) : 0;
    if (darkness != dark) {
        dark = darkness;
        placed = 0;
        moved = 1;
    }
    if (placed != t && (labs((long)(t - placed)) >= 20 || !placed)) {
        double lat, lon;
        int before = shown || galaxy_light > 0 || moon.strength > 0;
        shown = 0;
        moon.strength = moon.light = 0;
        snprintf(path, sizeof path, "%s/.local/state/sky-place", home ? home : "");
        f = fopen(path, "r");
        if (f) {
            if (fscanf(f, "%lf %lf", &lat, &lon) == 2) heavens((double)t, lat, lon, sun, frame_aspect);
            fclose(f);
        }
        moved |= before || shown || galaxy_light > 0 || moon.strength > 0;
        placed = t;
    }
    double was[2] = {shift[0], shift[1]};
    float before[] = {cover, puff, wet, snow};
    clouds(sun);
    int changed = moved || cover != before[0] || puff != before[1] || wet != before[2] || snow != before[3] || (cover > 0 && (was[0] != shift[0] || was[1] != shift[1]));
    float hazes[HAZES], sides[SIDES], apart = fabsf(remainderf(sun_bearing - WINDOW, 360));
    for (int j = 0; j < HAZES; j++) hazes[j] = logf(haze_at[j]);
    for (int j = 0; j < SIDES; j++) sides[j] = 180.0f * j / (SIDES - 1);
    int h, i, w;
    float hk, k, wk;
    place(hazes, HAZES, logf(haze), &h, &hk);
    place(sun_at, SUNS, sun, &i, &k);
    place(sides, SIDES, apart, &w, &wk);
    float next[ROWS][3];
    for (int r = 0; r < ROWS; r++)
        for (int c = 0; c < 3; c++) {
            float v = 0;
            for (int a = 0; a < 8; a++) {
                int dh = a & 1, di = a >> 1 & 1, dw = a >> 2;
                v += (dh ? hk : 1 - hk) * (di ? k : 1 - k) * (dw ? wk : 1 - wk) * sky_at[h + dh][i + di][w + dw][r][c];
            }
            next[r][c] = powf(10, v);
            if (dark > 0) {
                static const float natural[3] = {0.00024f, 0.00025f, 0.00032f};
                float city = 0;
                for (int a = 0; a < 4; a++) city += ((a & 1) ? hk : 1 - hk) * ((a >> 1) ? wk : 1 - wk) * sky_at[h + (a & 1)][0][w + (a >> 1)][r][c];
                next[r][c] = fmaxf(0, next[r][c] - dark * powf(10, city)) + dark * natural[c];
            }
        }
    static float lux = 50, rx = 0.437f, ry = 0.404f;
    float now_lux, now_x, now_y;
    if (room_now(&now_lux, &now_x, &now_y) &&
        (fabsf(logf(fmaxf(now_lux, 0.1f) / fmaxf(lux, 0.1f))) > 0.15f || fabsf(now_x - rx) > 0.004f || fabsf(now_y - ry) > 0.004f)) {
        lux = now_lux;
        rx = now_x;
        ry = now_y;
    }
    float shown_sky[ROWS][3], lights[3][3], sheet[1][3];
    appear((const float (*)[3])next, ROWS, (const float (*)[3])next, ROWS, lux, rx, ry, shown_sky);
    appear((const float (*)[3])cloud_light, 3, (const float (*)[3])next, ROWS, lux, rx, ry, lights);
    appear(&cloud_light[3], 1, &cloud_light[3], 1, lux, rx, ry, sheet);
    for (int r = 0; r < ROWS; r++)
        for (int c = 0; c < 3; c++) changed |= fabsf(shown_sky[r][c] - sky[r][c]) > 0.001f;
    for (int c = 0; c < 3; c++)
        changed |= fabsf(lights[0][c] - lit[c]) > 0.001f || fabsf(lights[2][c] - shadow[c]) > 0.001f || fabsf(sheet[0][c] - cast[c]) > 0.001f;
    memcpy(lit, lights[0], sizeof lit);
    memcpy(high, lights[1], sizeof high);
    memcpy(shadow, lights[2], sizeof shadow);
    memcpy(cast, sheet[0], sizeof cast);
    if (changed) memcpy(sky, shown_sky, sizeof sky);
    return changed | (preview << 1);
}

static void layout(void) {
    int32_t left = 0, top = 0, right = 0, bottom = 0, any = 0;
    for (struct output *o = outputs; o; o = o->next) {
        if (!o->wide || !o->tall) continue;
        if (!any || o->x < left) left = o->x;
        if (!any || o->y < top) top = o->y;
        if (!any || o->x + o->wide > right) right = o->x + o->wide;
        if (!any || o->y + o->tall > bottom) bottom = o->y + o->tall;
        any = 1;
    }
    if (!any) return;
    frame[0] = (float)left;
    frame[1] = (float)top;
    frame[2] = (float)(right - left);
    frame[3] = (float)(bottom - top);
    float aspect = frame[2] / frame[3];
    if (aspect != frame_aspect) {
        frame_aspect = aspect;
        replace = 1;
    }
}

static void trim_for(const struct output *o, float gain[3]) {
    gain[0] = gain[1] = gain[2] = 1;
    FILE *f = fopen(trim_path, "r");
    if (!f) return;
    char text[256];
    while (fgets(text, sizeof text, f)) {
        float found[3];
        int used = 0;
        if (sscanf(text, "%f %f %f %n", &found[0], &found[1], &found[2], &used) < 3 || !used) continue;
        if (found[0] < 0 || found[1] < 0 || found[2] < 0) continue;
        text[strcspn(text, "\n")] = 0;
        if (!text[used] || !strstr(o->model, text + used)) continue;
        memcpy(gain, found, sizeof found);
        break;
    }
    fclose(f);
}

static float linear(float v) {
    return v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f);
}

static int trim_matrix(const float gain[3], float out[9]) {
    static const float wide[3][3] = {{0.627404f, 0.329283f, 0.043313f}, {0.069097f, 0.919540f, 0.011362f}, {0.016391f, 0.088013f, 0.895595f}};
    static const float narrow[3][3] = {{1.660491f, -0.587641f, -0.072850f}, {-0.124550f, 1.132900f, -0.008349f}, {-0.018151f, -0.100579f, 1.118730f}};
    float white[3] = {linear(fminf(gain[0], 1)), linear(fminf(gain[1], 1)), linear(fminf(gain[2], 1))}, scale[3], top = 0;
    float level = fmaxf(white[0], fmaxf(white[1], white[2]));
    for (int i = 0; i < 3; i++) {
        scale[i] = fmaxf(0, wide[i][0] * white[0] + wide[i][1] * white[1] + wide[i][2] * white[2]);
        top = fmaxf(top, scale[i]);
    }
    if (top <= 0) return 0;
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) {
            out[3 * i + j] = 0;
            for (int k = 0; k < 3; k++) out[3 * i + j] += narrow[i][k] * scale[k] * level / top * wide[k][j];
        }
    }
    return 1;
}

static int canvas_for(int32_t width, int32_t height) {
    if (canvas && width == canvas_size[0] && height == canvas_size[1]) return 1;
    if (canvas) {
        glDeleteTextures(1, &canvas);
        glDeleteFramebuffers(1, &easel);
        canvas = 0;
    }
    glGenTextures(1, &canvas);
    glBindTexture(GL_TEXTURE_2D, canvas);
    glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA16F, width, height);
    glGenFramebuffers(1, &easel);
    glBindFramebuffer(GL_FRAMEBUFFER, easel);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, canvas, 0);
    int whole = glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    if (!whole) {
        glDeleteTextures(1, &canvas);
        glDeleteFramebuffers(1, &easel);
        canvas = 0;
        return 0;
    }
    canvas_size[0] = width;
    canvas_size[1] = height;
    return 1;
}

static void draw(struct output *o) {
    if (!eglMakeCurrent(egl, o->egl, o->egl, context)) return;
    eglSwapInterval(egl, 0);
    glViewport(0, 0, o->width, o->height);
    float gain[3], trim[9];
    trim_for(o, gain);
    int trimmed = (gain[0] != 1 || gain[1] != 1 || gain[2] != 1) && trim_matrix(gain, trim) && canvas_for(o->width, o->height);
    glBindFramebuffer(GL_FRAMEBUFFER, trimmed ? easel : 0);
    float part[4] = {
        (2 * (float)o->x + (float)o->wide - 2 * frame[0]) / frame[2] - 1,
        1 - (2 * (float)o->y + (float)o->tall - 2 * frame[1]) / frame[3],
        (float)o->wide / frame[2],
        (float)o->tall / frame[3],
    };
    glUseProgram(program);
    glUniform4fv(glGetUniformLocation(program, "part"), 1, part);
    glUniform1f(glGetUniformLocation(program, "aspect"), frame_aspect);
    glUniform1i(glGetUniformLocation(program, "height"), o->height);
    glUniform2f(glGetUniformLocation(program, "size"), (float)o->width, (float)o->height);
    glUniform1f(glGetUniformLocation(program, "grain"), o->dimmed ? 1.0f / (1.0f - dim) : 1.0f);
    glUniform3fv(glGetUniformLocation(program, "sky"), ROWS, sky[0]);
    glUniform1f(glGetUniformLocation(program, "cover"), cover);
    glUniform1f(glGetUniformLocation(program, "puff"), puff);
    glUniform1f(glGetUniformLocation(program, "wet"), wet);
    glUniform1f(glGetUniformLocation(program, "snow"), snow);
    glUniform1f(glGetUniformLocation(program, "side"), side);
    glUniform1f(glGetUniformLocation(program, "fringe"), fringe);
    glUniform2f(glGetUniformLocation(program, "shift"), (float)shift[0], (float)shift[1]);
    glUniform3fv(glGetUniformLocation(program, "lit"), 1, lit);
    glUniform3fv(glGetUniformLocation(program, "high"), 1, high);
    glUniform3fv(glGetUniformLocation(program, "shadow"), 1, shadow);
    glUniform3fv(glGetUniformLocation(program, "sheet_light"), 1, cast);
    glDrawArrays(GL_TRIANGLES, 0, 3);
    if (shown || galaxy_light > 0 || moon.strength > 0) {
        float unit = (float)o->height / 1800, whole = unit / part[3];
        glEnable(GL_BLEND);
        glBlendFunc(GL_DST_ALPHA, GL_ONE);
        glColorMask(1, 1, 1, 0);
        if (galaxy_light > 0) {
            glUseProgram(glow);
            glUniform4fv(glGetUniformLocation(glow, "part"), 1, part);
            glUniform1f(glGetUniformLocation(glow, "aspect"), frame_aspect);
            glUniform1f(glGetUniformLocation(glow, "strength"), galaxy_light);
            glUniformMatrix3fv(glGetUniformLocation(glow, "galaxy"), 1, GL_FALSE, galaxy);
            glDrawArrays(GL_TRIANGLES, 0, 3);
        }
        if (shown) {
            glUseProgram(dots);
            glUniform1f(glGetUniformLocation(dots, "unit"), unit);
            glUniform1f(glGetUniformLocation(dots, "deep"), dark);
            glUniform4fv(glGetUniformLocation(dots, "part"), 1, part);
            glEnableVertexAttribArray(0);
            glVertexAttribPointer(0, 4, GL_FLOAT, GL_FALSE, 0, points);
            glDrawArrays(GL_POINTS, 0, shown);
            glDisableVertexAttribArray(0);
        }
        if (moon.strength > 0) {
            glUseProgram(disc);
            glUniform1f(glGetUniformLocation(disc, "unit"), whole);
            glUniform2f(glGetUniformLocation(disc, "at"), (moon.x - part[0]) / part[2], (moon.y - part[1]) / part[3]);
            glUniform3fv(glGetUniformLocation(disc, "sun"), 1, moon.sun);
            glUniform2fv(glGetUniformLocation(disc, "north"), 1, moon.north);
            glUniform2f(glGetUniformLocation(disc, "strength"), moon.strength, moon.light);
            glDrawArrays(GL_POINTS, 0, 1);
        }
        glDisable(GL_BLEND);
    }
    if (trimmed) {
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glUseProgram(tint);
        glUniformMatrix3fv(glGetUniformLocation(tint, "trim"), 1, GL_TRUE, trim);
        glBindTexture(GL_TEXTURE_2D, canvas);
        glDrawArrays(GL_TRIANGLES, 0, 3);
    }
    glColorMask(0, 0, 0, 1);
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glColorMask(1, 1, 1, 1);
    eglSwapBuffers(egl, o->egl);
    o->drawn = 1;
}

static void configure(void *data, struct zwlr_layer_surface_v1 *layer, uint32_t serial, uint32_t width, uint32_t height) {
    struct output *o = data;
    zwlr_layer_surface_v1_ack_configure(layer, serial);
    if (!width || !height) return;
    wp_viewport_set_destination(o->viewport, (int32_t)width, (int32_t)height);
    if (o->wide != (int32_t)width || o->tall != (int32_t)height) {
        o->wide = (int32_t)width;
        o->tall = (int32_t)height;
        relaid = 1;
        layout();
    }
    if (!o->window) {
        o->window = wl_egl_window_create(o->surface, o->width, o->height);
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
    if (o->surface || !compositor || !shell || !viewporter || !o->label[0] || !o->width) return;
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
    (void)wl; (void)w; (void)h; (void)subpixel;
    struct output *o = data;
    snprintf(o->model, sizeof o->model, "%s %s", make, model);
    o->turned = transform & 1;
    if (o->x != x || o->y != y) relaid = 1;
    o->x = x;
    o->y = y;
}
static void mode(void *data, struct wl_output *wl, uint32_t flags, int32_t w, int32_t h, int32_t refresh) {
    (void)wl; (void)refresh;
    struct output *o = data;
    if (!(flags & WL_OUTPUT_MODE_CURRENT)) return;
    o->mode[0] = w;
    o->mode[1] = h;
}
static void done(void *data, struct wl_output *wl) {
    (void)wl;
    struct output *o = data;
    int32_t width = o->mode[o->turned], height = o->mode[!o->turned];
    int resized = o->window && (width != o->width || height != o->height);
    o->width = width;
    o->height = height;
    if (resized) wl_egl_window_resize(o->window, width, height, 0, 0);
    if (resized && o->egl != EGL_NO_SURFACE) draw(o);
    start(o);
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
            eglDestroySurface(egl, o->egl);
        }
        if (o->window) wl_egl_window_destroy(o->window);
        if (o->layer) zwlr_layer_surface_v1_destroy(o->layer);
        if (o->viewport) wp_viewport_destroy(o->viewport);
        if (o->surface) wl_surface_destroy(o->surface);
        wl_output_destroy(o->wl);
        free(o);
        relaid = 1;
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
        EGL_RED_SIZE, 16, EGL_GREEN_SIZE, 16, EGL_BLUE_SIZE, 16, EGL_ALPHA_SIZE, 16, EGL_NONE,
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
        "uniform int height;\n"
        "uniform float grain;\n"
        "uniform vec3 sky[16];\n"
        "uniform float cover, puff, wet, snow, side, fringe;\n"
        "uniform vec2 shift, size;\n"
        "uniform vec4 part;\n"
        "uniform float aspect;\n"
        "uniform vec3 lit, high, shadow, sheet_light;\n"
        "out vec4 colour;\n"
        "float open = 1.0;\n"
        "const float white = 150.0 / 10000.0;\n"
        "vec3 encoded(vec3 c) { return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c)); }\n"
        "vec3 signal(vec3 y) { vec3 p = pow(y, vec3(0.1593017578125)); return pow((0.8359375 + 18.8515625 * p) / (1.0 + 18.6875 * p), vec3(78.84375)); }\n"
        "vec3 light(vec3 e) { vec3 p = pow(e, vec3(1.0 / 78.84375)); return pow(max(p - 0.8359375, 0.0) / (18.8515625 - 18.6875 * p), vec3(1.0 / 0.1593017578125)); }\n"
        "float hash(uvec3 v) { v = v * 1664525u + 1013904223u; v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; v ^= v >> 16u;\n"
        "  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; return float(v.x >> 8u) / 16777216.0; }\n"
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
        "float cloud_sum(vec2 p) {\n"
        "  p += 0.7 * vec2(lump(p * 0.6 + 31.0), lump(p * 0.6 + 77.0));\n"
        "  float sum = 0.0, size = 0.5;\n"
        "  for (int i = 0; i < 5; i++) { sum += size * lump(p); p = mat2(1.6, 1.2, -1.2, 1.6) * p + 17.0; size *= 0.5; }\n"
        "  return sum; }\n"
        "float cloud(vec2 p, float y) {\n"
        "  float sum = cloud_sum(p);\n"
        "  float edge = mix(0.72, 0.18, sqrt(cover)) + 0.16 * (1.0 - cover) * (y - 0.3);\n"
        "  return smoothstep(edge, edge + 0.30, sum); }\n"
        "vec2 overhead(float x, float y) {\n"
        "  float far = 1.0 / tan(radians(7.0 + 43.0 * pow(clamp(y, 0.0, 1.0), 1.4)));\n"
        "  return vec2(x * (0.6 + 0.4 * far) * 1.3, far * 1.5) + shift; }\n"
        "float round_lumps(vec2 p) {\n"
        "  vec2 f = floor(p), t = p - f; float least = 1.0;\n"
        "  for (int j = -1; j < 2; j++) for (int i = -1; i < 2; i++) {\n"
        "    ivec2 at = ivec2(f) + ivec2(i, j);\n"
        "    vec2 d = vec2(i, j) + 0.15 + 0.7 * vec2(hash(uvec3(at, 11)), hash(uvec3(at, 12))) - t;\n"
        "    least = min(least, dot(d, d)); }\n"
        "  return 1.0 - least; }\n"
        "float billow(vec2 p) {\n"
        "  p += 0.35 * vec2(lump(p * 1.1 + 5.0), lump(p * 1.1 + 60.0));\n"
        "  return 0.58 * round_lumps(p) + 0.27 * round_lumps(p * 2.3 + 7.0) + 0.15 * round_lumps(p * 5.1 + 19.0); }\n"
        "vec3 heaps(vec3 c, float x, float y) {\n"
        "  vec3 gloom = vec3(shadow.x * mix(1.03, 0.70, wet), mix(shadow.yz, vec2(-0.004, -0.022), wet));\n"
        "  vec3 haze = above(0.10);\n"
        "  c = mix(c, vec3(c.x * 0.93, c.yz * 0.6), wet * 0.7);\n"
        "  for (int i = 0; i < 6; i++) {\n"
        "    float near = float(i) / 5.0, wide = mix(6.5, 1.25, pow(near, 0.75));\n"
        "    float base = mix(0.09, 0.60, near * near * 0.5 + near * 0.5), tall = mix(0.07, 0.30, near) * mix(1.0, 1.35, wet);\n"
        "    float u = x * wide + float(i) * 13.7 + shift.x * 2.0;\n"
        "    base += mix(0.02, 0.13, near) * (lump(vec2(u * 0.35, float(i) * 9.0 + 3.0)) - 0.5);\n"
        "    float v = (y - base) / tall;\n"
        "    float some = lump(vec2(u * 0.75, float(i) * 5.3)) * 0.75 + lump(vec2(u * 1.9, float(i) * 3.1 + 40.0)) * 0.25;\n"
        "    float rise = clamp((some - 0.78 + 0.70 * cover) / 0.42, 0.0, 1.3), dome = sqrt(rise);\n"
        "    vec2 p = vec2(u, (y - base) * wide * 1.3) * 2.6;\n"
        "    float lumps = billow(p), toward = billow(p + vec2(0.16, 0.24));\n"
        "    float body = dome - max(v, 0.0) - 0.45 + (lumps - 0.62) * 1.0;\n"
        "    float foot = smoothstep(-0.12, 0.10, v + (lumps - 0.7) * 0.25);\n"
        "    float thick = rise > 0.0 ? smoothstep(0.0, 0.20, body) * foot : 0.0;\n"
        "    float glow = clamp(0.18 + 0.75 * smoothstep(-0.05, 0.65, v) + 1.3 * (lumps - toward), 0.0, 1.0);\n"
        "    float far = 0.55 * (1.0 - near);\n"
        "    vec3 shade = mix(gloom, haze, far), bright = mix(lit, haze, far * 0.6);\n"
        "    float slant = x + 0.35 * (y - base), fall = smoothstep(0.45, 1.1, lump(vec2(slant * wide * 0.75 + float(i) * 13.7 + shift.x * 2.0, float(i) * 5.3)) + 0.35 * cover);\n"
        "    float veil = wet * fall * smoothstep(0.02, -0.25, v) * smoothstep(-0.02, base, y + 0.05) * (0.75 + 0.25 * lump(vec2(slant * wide * 7.0, float(i))));\n"
        "    c = mix(c, vec3(mix(gloom.x, haze.x, 0.3), gloom.yz), 0.85 * veil); open *= (1.0 - 0.85 * veil) * (1.0 - thick);\n"
        "    c = mix(c, mix(shade, bright, glow), 0.97 * thick); }\n"
        "  if (wet > 0.0) {\n"
        "    float roof = smoothstep(0.30, 0.62, cloud_sum(overhead(x, y) * 0.8 + 3.0) + 0.55 * (y - 0.62)) * smoothstep(0.45, 0.80, y);\n"
        "    float worn = cloud_sum(overhead(x, y) * 2.0 + 30.0);\n"
        "    c = mix(c, vec3(gloom.x * (0.82 + 0.40 * worn), gloom.yz), wet * roof); open *= pow(1.0 - roof, 2.0); }\n"
        "  return c; }\n"
        "vec3 blanket(float x, float y) {\n"
        "  vec2 p = overhead(x, y);\n"
        "  float broad = cloud_sum(p * 0.45), fine = cloud_sum(p * 1.3 + 50.0);\n"
        "  float level = sheet_light.x * mix(mix(1.0, 0.70, wet), 1.01, snow);\n"
        "  float rough = mix(mix(0.34, 0.16, smoothstep(0.0, 0.4, wet)), 0.07, snow);\n"
        "  float l = level * (1.0 + rough * ((broad - 0.48) * 1.3 + (fine - 0.48) * 0.5));\n"
        "  l *= mix(1.0, 0.90, wet * (1.0 - snow) * smoothstep(0.2, 1.0, y));\n"
        "  float scud = wet * (1.0 - snow) * smoothstep(0.50, 0.72, cloud_sum(vec2(x * 2.2 + shift.x * 3.0, y * 6.0) + 20.0)) * smoothstep(0.12, 0.3, y) * smoothstep(0.85, 0.5, y);\n"
        "  l *= 1.0 - 0.14 * scud;\n"
        "  float mist = smoothstep(mix(0.22, 0.5, max(wet, snow)), 0.0, y);\n"
        "  l = mix(l, level * mix(1.10, 1.06, snow), mist * 0.85);\n"
        "  vec2 tint = sheet_light.yz * mix(1.0, 0.5, snow);\n"
        "  return vec3(l, tint); }\n"
        "vec3 clouded(vec3 above, float x, float y) {\n"
        "  if (cover <= 0.0) return above;\n"
        "  if (puff > 0.5) return heaps(above, x, y);\n"
        "  float full = smoothstep(0.80, 0.97, cover);\n"
        "  open = 1.0 - full;\n"
        "  if (full >= 1.0) return blanket(x, y);\n"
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
        "  if (wet > 0.0) {\n"
        "    float heavy = min(1.0, 2.0 * wet) * (0.35 + 0.65 * smoothstep(0.25, 0.70, 0.75 * lump(vec2(x * 1.1 + shift.x, y * 1.7) + 23.0) + 0.25 * cloud_sum(overhead(x, y) * 0.8 + 83.0))) * smoothstep(0.0, 0.25, y);\n"
        "    base = vec3(base.x * (1.0 - 0.22 * heavy), mix(base.yz, vec2(-0.004, -0.026), heavy));\n"
        "    under = mix(under, vec3(base.x * 1.08, base.yz), 0.75 * heavy);\n"
        "    thick = mix(thick, here * 0.92, heavy); }\n"
        "  open *= pow(1.0 - here, 2.0);\n"
        "  vec3 broken = mix(above, mix(base, under, glow), thick);\n"
        "  return full > 0.0 ? mix(broken, blanket(x, y), full) : broken; }\n"
        "void main() {\n"
        "  ivec2 at = ivec2(int(gl_FragCoord.x), height - 1 - int(gl_FragCoord.y));\n"
        "  vec2 whole = (2.0 * gl_FragCoord.xy / size - 1.0) * part.zw + part.xy;\n"
        "  float x = whole.x * aspect / 1.6, y = 0.5 * whole.y + 0.5;\n"
        "  vec3 noise;\n"
        "  for (int i = 0; i < 3; i++) noise[i] = hash(uvec3(at, i)) - hash(uvec3(at, i + 3));\n"
        "  vec3 out_signal = signal(max(from_oklab(clouded(above(y), x, y)), 0.0) * white) + noise * grain / 1023.0;\n"
        "  colour = vec4(encoded(light(max(out_signal, 0.0)) / white), open);\n"
        "}\n"));
    dots = glCreateProgram();
    glAttachShader(dots, compile(GL_VERTEX_SHADER,
        "#version 300 es\n"
        "layout(location = 0) in vec4 star;\n"
        "uniform float unit, deep;\n"
        "uniform vec4 part;\n"
        "out vec3 tint;\n"
        "out float wide;\n"
        "void main() {\n"
        "  gl_Position = vec4((star.xy - part.xy) / part.zw, 0.0, 1.0); gl_PointSize = 14.0 * unit;\n"
        "  float peak = min(1.0, star.z) * (0.26 + 0.17 * star.z) / (1.0 + 0.12 * deep * star.z); wide = 2.2 + 0.55 * star.z;\n"
        "  vec3 warm = mix(vec3(1.0, 0.98, 0.95), vec3(1.0, 0.78, 0.56), clamp((star.w - 0.4) / 1.2, 0.0, 1.0));\n"
        "  tint = peak * mix(vec3(0.74, 0.85, 1.0), warm, clamp((star.w + 0.2) / 0.6, 0.0, 1.0)); }\n"));
    glAttachShader(dots, compile(GL_FRAGMENT_SHADER,
        "#version 300 es\n"
        "precision highp float;\n"
        "in vec3 tint;\n"
        "in float wide;\n"
        "out vec4 colour;\n"
        "void main() { vec2 p = (gl_PointCoord - 0.5) * 14.0; colour = vec4(min(tint, 1.3) * exp(-dot(p, p) / wide), 1.0); }\n"));
    glow = glCreateProgram();
    glAttachShader(glow, compile(GL_VERTEX_SHADER,
        "#version 300 es\n"
        "out vec2 at;\n"
        "void main() { at = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0); gl_Position = vec4(at, 0.0, 1.0); }\n"));
    glAttachShader(glow, compile(GL_FRAGMENT_SHADER,
        "#version 300 es\n"
        "precision highp float;\n"
        "in vec2 at;\n"
        "uniform float aspect, strength;\n"
        "uniform vec4 part;\n"
        "uniform mat3 galaxy;\n"
        "out vec4 colour;\n"
        "float hash(uvec3 v) { v = v * 1664525u + 1013904223u; v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; v ^= v >> 16u;\n"
        "  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; return float(v.x >> 8u) / 16777216.0; }\n"
        "float lump(vec3 p) {\n"
        "  vec3 f = floor(p), t = p - f; ivec3 i = ivec3(f) + 1000; t = t * t * (3.0 - 2.0 * t);\n"
        "  float a = mix(mix(hash(uvec3(i)), hash(uvec3(i + ivec3(1, 0, 0))), t.x), mix(hash(uvec3(i + ivec3(0, 1, 0))), hash(uvec3(i + ivec3(1, 1, 0))), t.x), t.y);\n"
        "  float b = mix(mix(hash(uvec3(i + ivec3(0, 0, 1))), hash(uvec3(i + ivec3(1, 0, 1))), t.x), mix(hash(uvec3(i + ivec3(0, 1, 1))), hash(uvec3(i + 1)), t.x), t.y);\n"
        "  return mix(a, b, t.z); }\n"
        "void main() {\n"
        "  const float reach = 0.630597, tall = 0.573576, deep = 0.819152;\n"
        "  vec2 whole = at * part.zw + part.xy;\n"
        "  vec2 p = vec2(whole.x * aspect, whole.y) * reach / 2.0;\n"
        "  float k = dot(p, p), depth = (1.0 - k) / (1.0 + k);\n"
        "  vec3 view = vec3(p * (1.0 + depth), depth), g = galaxy * view;\n"
        "  float height = view.y * deep + view.z * tall;\n"
        "  float b = degrees(asin(clamp(g.z, -1.0, 1.0))), l = degrees(atan(g.y, g.x));\n"
        "  float along = 0.35 + exp(-l * l / 1600.0) + 0.25 * exp(-(l - 80.0) * (l - 80.0) / 625.0) + 0.2 * exp(-(l + 75.0) * (l + 75.0) / 400.0);\n"
        "  float wide = 5.0 + 5.0 * exp(-l * l / 625.0);\n"
        "  float band = exp(-b * b / (2.0 * wide * wide)) + 0.22 * exp(-b * b / (12.0 * wide * wide));\n"
        "  float cloud = 0.5 * lump(g * 7.0) + 0.3 * lump(g * 17.0 + 9.0) + 0.2 * lump(g * 41.0 + 23.0);\n"
        "  float rift = 1.0 - 0.55 * exp(-(b - 1.0) * (b - 1.0) / 6.0) * smoothstep(0.45, 0.6, lump(g * 11.0 + 51.0)) * smoothstep(150.0, 60.0, abs(l));\n"
        "  float air = smoothstep(0.02, 0.2, height) * pow(10.0, -0.048 * (1.0 / (max(height, 0.0) + 0.05) - 0.95));\n"
        "  float grain = 0.92 + 0.16 * hash(uvec3(uvec2(gl_FragCoord.xy), 5u));\n"
        "  colour = vec4(vec3(0.82, 0.88, 1.0) * 0.085 * strength * along * band * (0.35 + 1.3 * cloud) * rift * air * grain, 1.0); }\n"));
    disc = glCreateProgram();
    glAttachShader(disc, compile(GL_VERTEX_SHADER,
        "#version 300 es\n"
        "uniform float unit;\n"
        "uniform vec2 at;\n"
        "void main() { gl_Position = vec4(at, 0.0, 1.0); gl_PointSize = 240.0 * unit; }\n"));
    glAttachShader(disc, compile(GL_FRAGMENT_SHADER,
        "#version 300 es\n"
        "precision highp float;\n"
        "uniform float unit;\n"
        "uniform vec3 sun;\n"
        "uniform vec2 north, strength;\n"
        "out vec4 colour;\n"
        "float sea(vec2 p, float x, float y, float r) { return smoothstep(r * 1.25, r * 0.6, length(p - vec2(x, y))); }\n"
        "void main() {\n"
        "  vec2 p = vec2(gl_PointCoord.x - 0.5, 0.5 - gl_PointCoord.y) * 10.0;\n"
        "  float r = length(p), edge = 0.04 / unit;\n"
        "  vec3 n = vec3(p, sqrt(max(0.0, 1.0 - r * r)));\n"
        "  vec2 q = vec2(dot(p, vec2(north.y, -north.x)), dot(p, north));\n"
        "  float seas = max(max(max(sea(q, -0.25, 0.50, 0.32), sea(q, 0.28, 0.45, 0.20)), max(sea(q, 0.45, 0.13, 0.24), sea(q, 0.80, 0.28, 0.10))),\n"
        "    max(max(sea(q, 0.70, -0.10, 0.16), sea(q, 0.50, -0.26, 0.10)), max(max(sea(q, -0.60, 0.18, 0.34), sea(q, -0.58, -0.40, 0.11)), sea(q, -0.25, -0.33, 0.22))));\n"
        "  float day = smoothstep(-0.02, 0.16, dot(n, sun)) * smoothstep(1.0 + edge, 1.0 - edge, r);\n"
        "  float glow = strength.y * 0.10 * exp(-max(r - 1.0, 0.0) * 1.1) * smoothstep(5.0, 3.0, r);\n"
        "  colour = vec4(vec3(1.0, 0.95, 0.80) * strength.x * day * (1.0 - 0.28 * seas) + vec3(0.85, 0.92, 1.0) * glow, 1.0); }\n"));
    tint = glCreateProgram();
    glAttachShader(tint, compile(GL_VERTEX_SHADER,
        "#version 300 es\n"
        "void main() { gl_Position = vec4(float(gl_VertexID % 2) * 4.0 - 1.0, float(gl_VertexID / 2) * 4.0 - 1.0, 0.0, 1.0); }\n"));
    glAttachShader(tint, compile(GL_FRAGMENT_SHADER,
        "#version 300 es\n"
        "precision highp float;\n"
        "uniform mat3 trim;\n"
        "uniform sampler2D drawn;\n"
        "out vec4 colour;\n"
        "void main() {\n"
        "  vec3 c = texelFetch(drawn, ivec2(gl_FragCoord.xy), 0).rgb;\n"
        "  c = trim * pow(max(c, 0.0), vec3(2.2));\n"
        "  colour = vec4(pow(max(c, 0.0), vec3(1.0 / 2.2)), 1.0); }\n"));
    GLint linked = 1;
    const GLuint all[] = {program, dots, disc, glow, tint};
    for (int i = 0; i < 5; i++) {
        GLint good = 0;
        glLinkProgram(all[i]);
        glGetProgramiv(all[i], GL_LINK_STATUS, &good);
        if (good) continue;
        linked = 0;
        GLuint parts[2];
        glGetAttachedShaders(all[i], 2, NULL, parts);
        for (int j = 0; j < 2; j++) {
            char log[2048] = "";
            glGetShaderInfoLog(parts[j], sizeof log, NULL, log);
            if (log[0]) fprintf(stderr, "shader: %s\n", log);
        }
    }
    return linked;
}

int main(int argc, char **argv) {
    display = wl_display_connect(NULL);
    if (!display) { fprintf(stderr, "no Wayland display\n"); return 1; }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !shell || !viewporter) { fprintf(stderr, "compositor lacks layer shell or viewporter\n"); return 1; }
    if (!graphics()) { fprintf(stderr, "no floating-point EGL surface available\n"); return 1; }
    if (argc > 1) dim = strtof(argv[1], NULL);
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
    const char *home = getenv("HOME");
    char folder[PATH_MAX], real[PATH_MAX];
    snprintf(trim_path, sizeof trim_path, "%s/.config/white-point-trim", home ? home : "");
    snprintf(folder, sizeof folder, "%s/.config", home ? home : "");
    if (realpath(trim_path, real)) {
        snprintf(trim_path, sizeof trim_path, "%s", real);
        snprintf(folder, sizeof folder, "%s", real);
        char *slash = strrchr(folder, '/');
        if (slash) *slash = 0;
    }
    int watch = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (watch >= 0) inotify_add_watch(watch, folder, IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE);
    for (struct output *o = outputs; o; o = o->next) {
        if (o->egl != EGL_NO_SURFACE && o->drawn) draw(o);
    }
    char pending[4096];
    size_t held = 0;
    for (;;) {
        while (wl_display_prepare_read(display) != 0) wl_display_dispatch_pending(display);
        wl_display_flush(display);
        struct pollfd fds[3] = {{.fd = wl_display_get_fd(display), .events = POLLIN}, {.fd = watch, .events = POLLIN},
                                {.fd = events, .events = POLLIN}};
        int woke = poll(fds, events >= 0 ? 3 : 2, relaid ? 0 : previewing && rest > 1000 ? 1000 : rest);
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
        int again = relaid;
        relaid = 0;
        if (fds[1].revents & POLLIN) {
            char moved[4096];
            while (read(watch, moved, sizeof moved) > 0) {}
            again = 1;
        }
        if (again) layout();
        int turned = look_up();
        previewing = turned >> 1;
        if ((turned & 1) || again) {
            for (struct output *o = outputs; o; o = o->next) {
                if (o->egl != EGL_NO_SURFACE && o->drawn) draw(o);
            }
        }
        if (events >= 0 && (fds[2].revents & (POLLIN | POLLHUP))) {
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
