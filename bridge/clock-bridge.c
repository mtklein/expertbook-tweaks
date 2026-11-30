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

struct bridge {
    struct pw_main_loop *loop;
    struct pw_stream *in, *out, *warm;
    uint64_t heard, heard_before;
    int quiet_ticks, warming;
    float ring[RING][CHANNELS];
    uint64_t written;
    double read;
    int running;
    uint32_t in_block, out_block;
    double level, drift;
    uint32_t starved;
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
        float peak = 0;
        for (uint32_t i = 0; i < frames; i++) {
            float *slot = b->ring[(b->written + i) % RING];
            slot[0] = samples[i * CHANNELS];
            slot[1] = samples[i * CHANNELS + 1];
            peak = fmaxf(peak, fmaxf(fabsf(slot[0]), fabsf(slot[1])));
        }
        if (peak > 1e-4f) b->heard += frames;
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
    double target = b->in_block + b->out_block + TAPS + 32;
    double held = (double)b->written - b->read;
    if (b->running && (held < TAPS || held > RING - 2048)) {
        b->running = 0;
    }
    if (!b->running && held >= target) {
        b->read = (double)b->written - target;
        b->level = target;
        b->drift = 0;
        b->running = 1;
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
        double seconds = (double)frames / RATE;
        b->level += (held - b->level) * fmin(1.0, seconds / 1.0);
        double error = (b->level - target) / RATE;
        b->drift += error * 0.002 * seconds;
        if (b->drift > 0.001) b->drift = 0.001;
        if (b->drift < -0.001) b->drift = -0.001;
        double step = 1.0 + error * 0.05 + b->drift;
        if (step > 1.002) step = 1.002;
        if (step < 0.998) step = 0.998;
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
    if (!b->warm) return;
    b->quiet_ticks = b->heard != b->heard_before ? 0 : b->quiet_ticks + 1;
    b->heard_before = b->heard;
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
        PW_KEY_NODE_PASSIVE, "true", PW_KEY_NODE_DONT_RECONNECT, "false", NULL), &in_events, b);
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
            struct timespec every = {.tv_sec = 0, .tv_nsec = 500000000};
            pw_loop_update_timer(loop, pw_loop_add_timer(loop, on_tick, b), &every, &every, false);
        }
    }
    pw_main_loop_run(b->loop);
    pw_stream_destroy(b->in);
    pw_stream_destroy(b->out);
    pw_main_loop_destroy(b->loop);
    pw_deinit();
    return 0;
}
