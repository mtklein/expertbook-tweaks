#include <math.h>
#include <pipewire/pipewire.h>
#include <signal.h>
#include <spa/param/audio/format-utils.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define RATE 48000
#define CHANNELS 2
#define RING 32768
#define TAPS 16
#define PHASES 128

struct pace {
    uint64_t frames0, frames1, frames;
    int64_t time0, time1, time;
    double rate;
};

static int64_t stream_time(struct pw_stream *stream, uint64_t *ticks) {
    struct pw_time now;
    if (pw_stream_get_time_n(stream, &now, sizeof now) == 0 && now.now > 0 && now.rate.denom > 0) {
        *ticks = (uint64_t)((double)now.ticks * RATE * now.rate.num / now.rate.denom);
        return now.now;
    }
    *ticks = 0;
    return 0;
}

static void pace(struct pace *p, uint64_t frames, int64_t time) {
    if (p->time == 0 || time - p->time > 200000000) {
        p->frames0 = p->frames1 = frames;
        p->time0 = p->time1 = time;
        p->rate = 0;
    } else if (time - p->time1 > 20000000000LL) {
        p->frames0 = p->frames1;
        p->time0 = p->time1;
        p->frames1 = frames;
        p->time1 = time;
    }
    p->frames = frames;
    p->time = time;
    if (time - p->time0 > 3000000000LL) p->rate = (double)(frames - p->frames0) / (double)(time - p->time0);
    if (p->rate != 0 && fabs(p->rate * 1e9 / RATE - 1.0) > 0.005) {
        p->frames0 = p->frames1 = frames;
        p->time0 = p->time1 = time;
        p->rate = 0;
    }
}

struct bridge {
    struct pw_main_loop *loop;
    struct pw_stream *in, *out, *warm;
    uint64_t heard, heard_before;
    int quiet_ticks, warming;
    float ring[RING][CHANNELS];
    uint64_t written;
    double read;
    int running;
    uint32_t in_block, out_block, in_small, out_small;
    uint32_t starved;
    struct pace in_pace, out_pace;
    uint64_t mark;
    double ratio;
    double seen_held, seen_target, seen_step;
    uint32_t restarts, settled;
    char status[512];
    float sinc[PHASES + 1][TAPS];
};

static void table(struct bridge *b) {
    for (int p = 0; p <= PHASES; p++) {
        double sum = 0;
        for (int t = 0; t < TAPS; t++) {
            double x = t - (TAPS / 2 - 1) - (double)p / PHASES;
            double window = 0.5 + 0.5 * cos(M_PI * x / (TAPS / 2));
            double value = (fabs(x) < 1e-9 ? 1.0 : sin(M_PI * x) / (M_PI * x)) * (fabs(x) < TAPS / 2 ? window : 0);
            b->sinc[p][t] = (float)value;
            sum += value;
        }
        for (int t = 0; t < TAPS; t++) b->sinc[p][t] /= (float)sum;
    }
}

static void on_in(void *data) {
    struct bridge *b = data;
    struct pw_buffer *buffer = pw_stream_dequeue_buffer(b->in);
    if (!buffer) return;
    struct spa_data *d = &buffer->buffer->datas[0];
    if (d->data) {
        const float *samples = SPA_PTROFF(d->data, d->chunk->offset, const float);
        uint32_t frames = d->chunk->size / (sizeof(float) * CHANNELS);
        if (frames > b->in_block) b->in_block = frames;
        else if (frames < b->in_block && ++b->in_small > 500) b->in_block = frames;
        if (frames >= b->in_block) b->in_small = 0;
        float peak = 0;
        for (uint32_t i = 0; i < frames; i++) {
            float *slot = b->ring[(b->written + i) % RING];
            slot[0] = samples[i * CHANNELS];
            slot[1] = samples[i * CHANNELS + 1];
            peak = fmaxf(peak, fmaxf(fabsf(slot[0]), fabsf(slot[1])));
        }
        if (peak > 1e-4f) b->heard += frames;
        uint64_t ticks;
        int64_t now = stream_time(b->in, &ticks);
        if (now) {
            pace(&b->in_pace, ticks, now);
            b->mark = b->written;
        }
        b->written += frames;
    }
    pw_stream_queue_buffer(b->in, buffer);
}

static void on_out(void *data) {
    struct bridge *b = data;
    struct pw_buffer *buffer = pw_stream_dequeue_buffer(b->out);
    if (!buffer) return;
    struct spa_data *d = &buffer->buffer->datas[0];
    if (!d->data) {
        pw_stream_queue_buffer(b->out, buffer);
        return;
    }
    float *samples = d->data;
    uint32_t stride = sizeof(float) * CHANNELS;
    uint32_t frames = d->maxsize / stride;
    if (buffer->requested && buffer->requested < frames) frames = (uint32_t)buffer->requested;
    if (frames > b->out_block) b->out_block = frames;
    else if (frames < b->out_block && ++b->out_small > 2000) b->out_block = frames;
    if (frames >= b->out_block) b->out_small = 0;
    double target = b->in_block + b->out_block + 256;
    uint64_t ticks;
    int64_t now = stream_time(b->out, &ticks);
    if (now) pace(&b->out_pace, ticks, now);
    else now = b->out_pace.time;
    double nominal = (double)RATE / 1e9;
    double arriving = nominal;
    int fresh = b->in_pace.time != 0 && now - b->in_pace.time < 200000000;
    double head = (double)b->mark + arriving * (double)(now - b->in_pace.time);
    double held = head - b->read;
    if (b->running && (!fresh || held < TAPS || held > RING - 4096)) b->running = 0;
    if (!b->running && fresh && (double)b->written - (head - target) > TAPS && b->written > (uint64_t)target + TAPS) {
        b->read = head - target;
        b->running = 1;
        b->restarts++;
        b->settled = 0;
        held = target;
    }
    if (!b->running) {
        memset(samples, 0, frames * stride);
        if (++b->starved > 200) {
            b->starved = 0;
            b->in_block = 0;
        }
    } else {
        b->starved = 0;
        if (fabs(held - target) > (b->settled < 400 ? 24 : 96)) {
            b->read = head - target;
            held = target;
            b->restarts++;
            b->settled = 0;
        }
        if (b->settled < 400) b->settled++;
        double error = (held - target) / RATE;
        double seconds = (double)frames / RATE;
        b->ratio += error * 0.0004 * seconds;
        if (b->ratio > 1.0003) b->ratio = 1.0003;
        if (b->ratio < 0.9997) b->ratio = 0.9997;
        double trim = error * 0.04;
        if (trim > 100e-6) trim = 100e-6;
        if (trim < -100e-6) trim = -100e-6;
        double step = b->ratio + trim;
        b->seen_held = held;
        b->seen_target = target;
        b->seen_step = step;
        for (uint32_t i = 0; i < frames; i++) {
            uint64_t whole = (uint64_t)b->read;
            double part = b->read - (double)whole;
            if (whole + TAPS >= b->written) {
                samples[i * CHANNELS] = samples[i * CHANNELS + 1] = 0;
                continue;
            }
            double phase = part * PHASES;
            int p = (int)phase;
            float mix = (float)(phase - p);
            float left = 0, right = 0;
            for (int t = 0; t < TAPS; t++) {
                float weight = b->sinc[p][t] + (b->sinc[p + 1][t] - b->sinc[p][t]) * mix;
                const float *slot = b->ring[(whole + t) % RING];
                left += slot[0] * weight;
                right += slot[1] * weight;
            }
            samples[i * CHANNELS] = left;
            samples[i * CHANNELS + 1] = right;
            b->read += step;
        }
    }
    d->chunk->offset = 0;
    d->chunk->stride = stride;
    d->chunk->size = frames * stride;
    pw_stream_queue_buffer(b->out, buffer);
}

static void on_warm(void *data) {
    struct bridge *b = data;
    struct pw_buffer *buffer = pw_stream_dequeue_buffer(b->warm);
    if (buffer) pw_stream_queue_buffer(b->warm, buffer);
}

static void on_tick(void *data, uint64_t expirations) {
    (void)expirations;
    struct bridge *b = data;
    b->quiet_ticks = b->heard != b->heard_before ? 0 : b->quiet_ticks + 1;
    b->heard_before = b->heard;
    FILE *f = fopen(b->status, "w");
    if (f) {
        fprintf(f, "running %d held %.1f target %.0f ratio %.7f step %.7f restarts %u in %u out %u quiet %d\n",
                b->running, b->seen_held, b->seen_target, b->ratio, b->seen_step, b->restarts, b->in_block, b->out_block, b->quiet_ticks);
        fclose(f);
    }
    if (!b->warm) return;
    int wanted = b->quiet_ticks < 8;
    if (wanted != b->warming) {
        b->warming = wanted;
        pw_stream_set_active(b->warm, wanted);
    }
}

static const struct pw_stream_events warm_events = {PW_VERSION_STREAM_EVENTS, .process = on_warm};
static const struct pw_stream_events in_events = {PW_VERSION_STREAM_EVENTS, .process = on_in};
static const struct pw_stream_events out_events = {PW_VERSION_STREAM_EVENTS, .process = on_out};

static void quit(void *data, int signal_number) {
    (void)signal_number;
    pw_main_loop_quit(((struct bridge *)data)->loop);
}

int main(int argc, char **argv) {
    if (argc != 3 && argc != 4) {
        fprintf(stderr, "usage: clock-bridge SINK NODE-NAME [KEEP-WARM-SOURCE]\n");
        return 2;
    }
    struct bridge *b = calloc(1, sizeof *b);
    table(b);
    b->ratio = 1.0;
    pw_init(&argc, &argv);
    b->loop = pw_main_loop_new(NULL);
    struct pw_loop *loop = pw_main_loop_get_loop(b->loop);
    pw_loop_add_signal(loop, SIGINT, quit, b);
    pw_loop_add_signal(loop, SIGTERM, quit, b);

    uint8_t space[1024];
    struct spa_pod_builder builder = SPA_POD_BUILDER_INIT(space, sizeof space);
    const struct spa_pod *format[1];
    format[0] = spa_format_audio_raw_build(&builder, SPA_PARAM_EnumFormat,
        &SPA_AUDIO_INFO_RAW_INIT(.format = SPA_AUDIO_FORMAT_F32, .channels = CHANNELS, .rate = RATE,
                                 .position = {SPA_AUDIO_CHANNEL_FL, SPA_AUDIO_CHANNEL_FR}));

    char name[256];
    snprintf(name, sizeof name, "%s.in", argv[2]);
    b->in = pw_stream_new_simple(loop, name, pw_properties_new(
        PW_KEY_MEDIA_TYPE, "Audio", PW_KEY_MEDIA_CATEGORY, "Capture", PW_KEY_MEDIA_ROLE, "DSP",
        PW_KEY_NODE_NAME, name, PW_KEY_TARGET_OBJECT, argv[1], PW_KEY_STREAM_CAPTURE_SINK, "true",
        PW_KEY_NODE_PASSIVE, "true", PW_KEY_NODE_LATENCY, "512/48000", NULL), &in_events, b);
    snprintf(name, sizeof name, "%s", argv[2]);
    b->out = pw_stream_new_simple(loop, name, pw_properties_new(
        PW_KEY_MEDIA_TYPE, "Audio", PW_KEY_MEDIA_CATEGORY, "Playback", PW_KEY_MEDIA_ROLE, "DSP",
        PW_KEY_NODE_NAME, name, PW_KEY_NODE_AUTOCONNECT, "false", PW_KEY_NODE_PASSIVE, "true", NULL), &out_events, b);
    if (!b->in || !b->out) return 1;
    pw_stream_connect(b->in, PW_DIRECTION_INPUT, PW_ID_ANY,
        PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS | PW_STREAM_FLAG_RT_PROCESS, format, 1);
    pw_stream_connect(b->out, PW_DIRECTION_OUTPUT, PW_ID_ANY,
        PW_STREAM_FLAG_MAP_BUFFERS | PW_STREAM_FLAG_RT_PROCESS, format, 1);
    if (argc == 4) {
        snprintf(name, sizeof name, "%s.warm", argv[2]);
        b->quiet_ticks = 8;
        b->warm = pw_stream_new_simple(loop, name, pw_properties_new(
            PW_KEY_MEDIA_TYPE, "Audio", PW_KEY_MEDIA_CATEGORY, "Capture", PW_KEY_MEDIA_ROLE, "DSP",
            PW_KEY_NODE_NAME, name, PW_KEY_TARGET_OBJECT, argv[3], NULL), &warm_events, b);
        if (b->warm) {
            pw_stream_connect(b->warm, PW_DIRECTION_INPUT, PW_ID_ANY,
                PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS | PW_STREAM_FLAG_RT_PROCESS | PW_STREAM_FLAG_INACTIVE, format, 1);
        }
    }
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    snprintf(b->status, sizeof b->status, "%s/clock-%s", runtime ? runtime : "/tmp", argv[2]);
    struct timespec every = {.tv_sec = 0, .tv_nsec = 500000000};
    pw_loop_update_timer(loop, pw_loop_add_timer(loop, on_tick, b), &every, &every, false);
    pw_main_loop_run(b->loop);
    pw_stream_destroy(b->in);
    pw_stream_destroy(b->out);
    pw_main_loop_destroy(b->loop);
    pw_deinit();
    return 0;
}
