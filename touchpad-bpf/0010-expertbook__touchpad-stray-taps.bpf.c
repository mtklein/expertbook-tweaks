// SPDX-License-Identifier: GPL-2.0-only

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>

#define PRESS 6
#define TRAVEL 22
#define HOLD_NS 100000000ULL
#define STALE_NS 200000000ULL

#define REPORT_ID 0x54
#define REPORT_SIZE 69
#define MAX_FINGERS 5
#define FIRST_FINGER 6
#define STRIDE 7
#define CONFIDENT 0x01
#define TIP_SWITCH 0x02

enum { T_NONE, T_PENDING, T_ACCEPTED };

struct stray_track {
	__u64 since;
	__u64 seen;
	__s32 x0;
	__s32 y0;
	__u32 status;
};

static struct stray_track tracks[16];

extern __u8 *hid_bpf_get_data(struct hid_bpf_ctx *ctx, unsigned int offset, const size_t __sz) __ksym;

struct hid_bpf_probe_args {
	unsigned int hid;
	unsigned int rdesc_size;
	unsigned char rdesc[4096];
	int retval;
};

union {
	struct {
		__uint(name, 0);
		__uint(bus, 0x18);
		__uint(group, 0x0004);
		__uint(vid, 0x093A);
		__uint(pid, 0x4F05);
	} touchpad;
} _device_ids SEC(".hid_bpf_config");

SEC("struct_ops/hid_device_event")
int BPF_PROG(stray_taps, struct hid_bpf_ctx *hctx)
{
	__u8 *data = hid_bpf_get_data(hctx, 0, REPORT_SIZE);
	__u64 now = bpf_ktime_get_ns();
	__u32 count, fingers = 0, pressure = 0;
	int i;

	if (!data || data[0] != REPORT_ID)
		return 0;

	count = data[1] >> 4;
	if (count > MAX_FINGERS)
		count = MAX_FINGERS;

	for (i = 0; i < MAX_FINGERS; i++) {
		__u8 *f = data + FIRST_FINGER + STRIDE * i;
		__u32 p;

		if (i >= count)
			break;
		if (!(f[0] & TIP_SWITCH))
			continue;
		if (f[0] & CONFIDENT)
			fingers++;
		p = f[5] | (f[6] << 8);
		if (p > pressure)
			pressure = p;
	}

	for (i = 0; i < MAX_FINGERS; i++) {
		__u8 *f = data + FIRST_FINGER + STRIDE * i;
		struct stray_track *t = &tracks[(f[0] >> 4) & 15];
		__s32 x, y, dx, dy;

		if (i >= count)
			break;
		if (!(f[0] & TIP_SWITCH)) {
			t->status = T_NONE;
			continue;
		}
		x = f[1] | (f[2] << 8);
		y = f[3] | (f[4] << 8);
		if (t->status == T_NONE || now - t->seen > STALE_NS) {
			t->status = T_PENDING;
			t->since = now;
			t->x0 = x;
			t->y0 = y;
		}
		t->seen = now;
		if (t->status != T_PENDING)
			continue;
		dx = x - t->x0;
		dy = y - t->y0;
		if (!(f[0] & CONFIDENT) || fingers > 1 || (data[1] & 1) || pressure >= PRESS ||
		    dx * dx + dy * dy >= TRAVEL * TRAVEL || now - t->since >= HOLD_NS)
			t->status = T_ACCEPTED;
		else
			f[0] &= ~TIP_SWITCH;
	}

	return 0;
}

SEC(".struct_ops.link")
struct hid_bpf_ops stray_taps_ops = {
	.hid_device_event = (void *)stray_taps,
};

SEC("syscall")
int probe(struct hid_bpf_probe_args *ctx)
{
	ctx->retval = 0;
	return 0;
}

char _license[] SEC("license") = "GPL";
