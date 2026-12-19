/* SPDX-License-Identifier: MIT */
/* Derived from PipeWire's spa/plugins/aec/aec-webrtc.cpp */
/* SPDX-FileCopyrightText: Copyright © 2021 Wim Taymans <wim.taymans@gmail.com> */
/* SPDX-FileCopyrightText: Copyright © 2021 Arun Raghavan <arun@asymptotic.io> */

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <memory>
#include <new>
#include <utility>
#include <vector>

#include <spa/interfaces/audio/aec.h>
#include <spa/support/log.h>
#include <spa/support/plugin.h>
#include <spa/utils/names.h>
#include <spa/utils/string.h>

#include <modules/audio_processing/include/audio_processing.h>
#include <speex/speex_echo.h>

static const int FIR = 63;
static const int DOWN = 3;

struct band {
	std::vector<float> taps;
	std::vector<std::vector<float>> mic_history, lift_history, mic_delay;
	std::vector<float> ref_history;

	void prepare(uint32_t mics, double rate)
	{
		taps.assign(FIR, 0.0f);
		double cutoff = 6500.0 / rate, sum = 0;
		for (int k = 0; k < FIR; k++) {
			double x = k - (FIR - 1) / 2.0;
			double sinc = x == 0 ? 2 * cutoff : std::sin(2 * M_PI * cutoff * x) / (M_PI * x);
			double window = 0.54 - 0.46 * std::cos(2 * M_PI * k / (FIR - 1));
			taps[k] = (float)(sinc * window);
			sum += taps[k];
		}
		for (auto &t : taps)
			t = (float)(t / sum);
		mic_history.assign(mics, std::vector<float>(FIR - 1, 0.0f));
		lift_history.assign(mics, std::vector<float>(FIR - 1, 0.0f));
		mic_delay.assign(mics, std::vector<float>(FIR - 1, 0.0f));
		ref_history.assign(FIR - 1, 0.0f);
	}

	void lower(std::vector<float> &history, const float *in, uint32_t n, float *out)
	{
		std::vector<float> line(history);
		line.insert(line.end(), in, in + n);
		for (uint32_t i = 0; i < n / DOWN; i++) {
			float acc = 0.0f;
			const float *at = line.data() + i * DOWN;
			for (int k = 0; k < FIR; k++)
				acc += taps[k] * at[FIR - 1 - k];
			out[i] = acc;
		}
		std::copy(line.end() - (FIR - 1), line.end(), history.begin());
	}

	void lift(std::vector<float> &history, const float *in, uint32_t n, float *out)
	{
		std::vector<float> line(history);
		line.resize(FIR - 1 + n * DOWN, 0.0f);
		for (uint32_t i = 0; i < n; i++)
			line[FIR - 1 + i * DOWN] = in[i] * DOWN;
		for (uint32_t i = 0; i < n * DOWN; i++) {
			float acc = 0.0f;
			const float *at = line.data() + i;
			for (int k = 0; k < FIR; k++)
				acc += taps[k] * at[FIR - 1 - k];
			out[i] = acc;
		}
		std::copy(line.end() - (FIR - 1), line.end(), history.begin());
	}
};

struct impl_data {
	struct spa_handle handle;
	struct spa_audio_aec aec;
	struct spa_log *log;
	std::unique_ptr<webrtc::AudioProcessing> apm;
	spa_audio_info_raw rec_info;
	spa_audio_info_raw out_info;
	spa_audio_info_raw play_info;
	std::unique_ptr<float *[]> play_buffer, rec_buffer, out_buffer;
	SpeexEchoState *tail = nullptr;
	uint32_t frame = 0;
	std::vector<spx_int16_t> rec16, play16, out16;
	std::vector<std::vector<float>> cleaned;
	struct band band;
	std::vector<float> low, mixed, estimate, lifted;
	std::vector<std::vector<float>> ref_line, ref_late;
	uint32_t ref_delay = 0;
};

SPA_LOG_TOPIC_DEFINE_STATIC(log_topic, "spa.aec.longtail");
#undef SPA_LOG_TOPIC_DEFAULT
#define SPA_LOG_TOPIC_DEFAULT &log_topic

static bool get_bool(const struct spa_dict *args, const char *key, bool fallback)
{
	if (auto str = spa_dict_lookup(args, key))
		return spa_atob(str);
	return fallback;
}

static int longtail_init2(void *object, const struct spa_dict *args,
		struct spa_audio_info_raw *rec_info, struct spa_audio_info_raw *out_info,
		struct spa_audio_info_raw *play_info)
{
	auto impl = static_cast<struct impl_data*>(object);
	int res;

	webrtc::AudioProcessing::Config config;
	config.echo_canceller.enabled = true;
	config.echo_canceller.mobile_mode = get_bool(args, "webrtc.mobile_mode", false);
	config.pipeline.multi_channel_capture = rec_info->channels > 1;
	config.pipeline.multi_channel_render = play_info->channels > 1;
	bool gain_control = get_bool(args, "webrtc.gain_control", false);
	config.gain_controller1.enabled = gain_control;
	config.gain_controller1.mode = webrtc::AudioProcessing::Config::GainController1::Mode::kAdaptiveDigital;
	config.gain_controller1.analog_level_minimum = 0;
	config.gain_controller1.analog_level_maximum = 255;
	config.gain_controller2.enabled = gain_control;
	config.high_pass_filter.enabled = get_bool(args, "webrtc.high_pass_filter", true);
	config.noise_suppression.enabled = get_bool(args, "webrtc.noise_suppression", true);
	config.noise_suppression.level = webrtc::AudioProcessing::Config::NoiseSuppression::kHigh;
	config.transient_suppression.enabled = get_bool(args, "webrtc.transient_suppression", true);
	config.voice_detection.enabled = get_bool(args, "webrtc.voice_detection", true);

	webrtc::ProcessingConfig pconfig = {{
		webrtc::StreamConfig(rec_info->rate, rec_info->channels, false),
		webrtc::StreamConfig(out_info->rate, out_info->channels, false),
		webrtc::StreamConfig(play_info->rate, play_info->channels, false),
		webrtc::StreamConfig(play_info->rate, play_info->channels, false),
	}};

	auto apm = std::unique_ptr<webrtc::AudioProcessing>(webrtc::AudioProcessingBuilder().Create());
	apm->ApplyConfig(config);
	if ((res = apm->Initialize(pconfig)) != webrtc::AudioProcessing::kNoError) {
		spa_log_error(impl->log, "Error initialising webrtc audio processing module: %d", res);
		return -EINVAL;
	}

	int milliseconds = 300;
	if (auto str = spa_dict_lookup(args, "longtail.ms"))
		milliseconds = atoi(str);
	if (impl->tail) {
		speex_echo_state_destroy(impl->tail);
		impl->tail = nullptr;
	}
	impl->frame = rec_info->rate / 100;
	uint32_t small = impl->frame / DOWN;
	if (milliseconds > 0 && rec_info->rate == play_info->rate && impl->frame % DOWN == 0) {
		int rate = rec_info->rate / DOWN;
		impl->tail = speex_echo_state_init_mc(small, rate / 1000 * milliseconds, rec_info->channels, 1);
		speex_echo_ctl(impl->tail, SPEEX_ECHO_SET_SAMPLING_RATE, &rate);
		impl->band.prepare(rec_info->channels, rec_info->rate);
	}
	impl->rec16.assign(small * rec_info->channels, 0);
	impl->out16.assign(small * rec_info->channels, 0);
	impl->play16.assign(small, 0);
	impl->cleaned.assign(rec_info->channels, std::vector<float>(impl->frame, 0.0f));
	impl->low.assign(small * rec_info->channels, 0.0f);
	impl->mixed.assign(impl->frame, 0.0f);
	impl->estimate.assign(small, 0.0f);
	impl->lifted.assign(impl->frame, 0.0f);

	int late = 0;
	if (auto str = spa_dict_lookup(args, "longtail.delay.ms"))
		late = std::max(0, atoi(str));
	impl->ref_delay = play_info->rate / 1000 * late;
	impl->ref_line.assign(play_info->channels, std::vector<float>(impl->ref_delay, 0.0f));
	impl->ref_late.assign(play_info->channels, std::vector<float>(play_info->rate / 100, 0.0f));

	impl->apm = std::move(apm);
	impl->rec_info = *rec_info;
	impl->out_info = *out_info;
	impl->play_info = *play_info;
	impl->play_buffer = std::make_unique<float *[]>(play_info->channels);
	impl->rec_buffer = std::make_unique<float *[]>(rec_info->channels);
	impl->out_buffer = std::make_unique<float *[]>(out_info->channels);
	return 0;
}

static int longtail_init(void *object, const struct spa_dict *args,
		const struct spa_audio_info_raw *info)
{
	struct spa_audio_info_raw rec_info = *info;
	struct spa_audio_info_raw out_info = *info;
	struct spa_audio_info_raw play_info = *info;
	int res = longtail_init2(object, args, &rec_info, &out_info, &play_info);
	if (rec_info.channels != out_info.channels)
		res = -EINVAL;
	return res;
}

static inline spx_int16_t to16(float v)
{
	float scaled = v * 32767.0f;
	return (spx_int16_t)std::lrintf(std::clamp(scaled, -32768.0f, 32767.0f));
}

static int longtail_run(void *object, const float *rec[], const float *play[], float *out[], uint32_t n_samples)
{
	auto impl = static_cast<struct impl_data*>(object);
	int res;
	webrtc::StreamConfig play_config(impl->play_info.rate, impl->play_info.channels, false);
	webrtc::StreamConfig rec_config(impl->rec_info.rate, impl->rec_info.channels, false);
	webrtc::StreamConfig out_config(impl->out_info.rate, impl->out_info.channels, false);
	unsigned int num_blocks = n_samples * 1000 / impl->play_info.rate / 10;

	if (n_samples * 1000 / impl->play_info.rate % 10 != 0) {
		spa_log_error(impl->log, "Buffers must be multiples of 10ms in length (currently %u samples)", n_samples);
		return -EINVAL;
	}

	uint32_t mics = impl->rec_info.channels, speakers = impl->play_info.channels, frame = impl->frame;
	for (size_t i = 0; i < num_blocks; i++) {
		for (size_t j = 0; j < speakers; j++)
			impl->play_buffer[j] = const_cast<float *>(play[j]) + play_config.num_frames() * i;
		if (impl->ref_delay) {
			size_t count = play_config.num_frames();
			for (size_t j = 0; j < speakers; j++) {
				auto &line = impl->ref_line[j];
				line.insert(line.end(), impl->play_buffer[j], impl->play_buffer[j] + count);
				std::copy(line.begin(), line.begin() + count, impl->ref_late[j].begin());
				line.erase(line.begin(), line.begin() + count);
				impl->play_buffer[j] = impl->ref_late[j].data();
			}
		}
		for (size_t j = 0; j < mics; j++)
			impl->rec_buffer[j] = const_cast<float *>(rec[j]) + rec_config.num_frames() * i;
		for (size_t j = 0; j < impl->out_info.channels; j++)
			impl->out_buffer[j] = out[j] + out_config.num_frames() * i;

		if (impl->tail) {
			uint32_t small = frame / DOWN;
			for (uint32_t s = 0; s < frame; s++) {
				float sum = 0.0f;
				for (uint32_t c = 0; c < speakers; c++)
					sum += impl->play_buffer[c][s];
				impl->mixed[s] = sum / speakers;
			}
			impl->band.lower(impl->band.ref_history, impl->mixed.data(), frame, impl->estimate.data());
			for (uint32_t s = 0; s < small; s++)
				impl->play16[s] = to16(impl->estimate[s]);
			for (uint32_t c = 0; c < mics; c++) {
				impl->band.lower(impl->band.mic_history[c], impl->rec_buffer[c], frame, impl->low.data() + c * small);
				for (uint32_t s = 0; s < small; s++)
					impl->rec16[s * mics + c] = to16(impl->low[c * small + s]);
			}
			speex_echo_cancellation(impl->tail, impl->rec16.data(), impl->play16.data(), impl->out16.data());
			for (uint32_t c = 0; c < mics; c++) {
				for (uint32_t s = 0; s < small; s++)
					impl->estimate[s] = impl->low[c * small + s] - impl->out16[s * mics + c] / 32767.0f;
				impl->band.lift(impl->band.lift_history[c], impl->estimate.data(), small, impl->lifted.data());
				auto &delay = impl->band.mic_delay[c];
				for (uint32_t s = 0; s < frame; s++) {
					float late = s < (uint32_t)(FIR - 1) ? delay[s] : impl->rec_buffer[c][s - (FIR - 1)];
					impl->cleaned[c][s] = late - impl->lifted[s];
				}
				std::copy(impl->rec_buffer[c] + frame - (FIR - 1), impl->rec_buffer[c] + frame, delay.begin());
				impl->rec_buffer[c] = impl->cleaned[c].data();
			}
		}

		if ((res = impl->apm->ProcessReverseStream(impl->play_buffer.get(),
					play_config, play_config, impl->play_buffer.get())) !=
				webrtc::AudioProcessing::kNoError) {
			spa_log_error(impl->log, "Processing reverse stream failed: %d", res);
		}

		impl->apm->set_stream_delay_ms((num_blocks - 1) * 10);

		if ((res = impl->apm->ProcessStream(impl->rec_buffer.get(),
					rec_config, out_config, impl->out_buffer.get())) !=
				webrtc::AudioProcessing::kNoError) {
			spa_log_error(impl->log, "Processing stream failed: %d", res);
		}
	}
	return 0;
}

static const struct spa_audio_aec_methods impl_aec = {
	.version = SPA_VERSION_AUDIO_AEC_METHODS,
	.add_listener = NULL,
	.init = longtail_init,
	.run = longtail_run,
	.init2 = longtail_init2,
};

static int impl_get_interface(struct spa_handle *handle, const char *type, void **interface)
{
	auto impl = reinterpret_cast<struct impl_data*>(handle);

	spa_return_val_if_fail(handle != NULL, -EINVAL);
	spa_return_val_if_fail(interface != NULL, -EINVAL);

	if (spa_streq(type, SPA_TYPE_INTERFACE_AUDIO_AEC))
		*interface = &impl->aec;
	else
		return -ENOENT;
	return 0;
}

static int impl_clear(struct spa_handle *handle)
{
	spa_return_val_if_fail(handle != NULL, -EINVAL);
	auto impl = reinterpret_cast<struct impl_data*>(handle);
	if (impl->tail)
		speex_echo_state_destroy(impl->tail);
	impl->~impl_data();
	return 0;
}

static size_t impl_get_size(const struct spa_handle_factory *factory, const struct spa_dict *params)
{
	return sizeof(struct impl_data);
}

static int impl_init(const struct spa_handle_factory *factory, struct spa_handle *handle,
		const struct spa_dict *info, const struct spa_support *support, uint32_t n_support)
{
	spa_return_val_if_fail(factory != NULL, -EINVAL);
	spa_return_val_if_fail(handle != NULL, -EINVAL);

	auto impl = new (handle) impl_data();

	impl->handle.get_interface = impl_get_interface;
	impl->handle.clear = impl_clear;
	impl->aec.iface = SPA_INTERFACE_INIT(
		SPA_TYPE_INTERFACE_AUDIO_AEC,
		SPA_VERSION_AUDIO_AEC,
		&impl_aec, impl);
	impl->aec.name = "longtail";
	impl->aec.info = NULL;
	impl->aec.latency = "480/48000";
	impl->log = static_cast<struct spa_log *>(spa_support_find(support, n_support, SPA_TYPE_INTERFACE_Log));
	spa_log_topic_init(impl->log, &log_topic);
	return 0;
}

static const struct spa_interface_info impl_interfaces[] = {
	{SPA_TYPE_INTERFACE_AUDIO_AEC,},
};

static int impl_enum_interface_info(const struct spa_handle_factory *factory,
		const struct spa_interface_info **info, uint32_t *index)
{
	spa_return_val_if_fail(factory != NULL, -EINVAL);
	spa_return_val_if_fail(info != NULL, -EINVAL);
	spa_return_val_if_fail(index != NULL, -EINVAL);

	switch (*index) {
	case 0:
		*info = &impl_interfaces[*index];
		break;
	default:
		return 0;
	}
	(*index)++;
	return 1;
}

static const struct spa_handle_factory spa_aec_longtail_factory = {
	SPA_VERSION_HANDLE_FACTORY,
	SPA_NAME_AEC,
	NULL,
	impl_get_size,
	impl_init,
	impl_enum_interface_info,
};

extern "C" {
SPA_LOG_TOPIC_ENUM_DEFINE_REGISTERED;
}

SPA_EXPORT
int spa_handle_factory_enum(const struct spa_handle_factory **factory, uint32_t *index)
{
	spa_return_val_if_fail(factory != NULL, -EINVAL);
	spa_return_val_if_fail(index != NULL, -EINVAL);

	switch (*index) {
	case 0:
		*factory = &spa_aec_longtail_factory;
		break;
	default:
		return 0;
	}
	(*index)++;
	return 1;
}
