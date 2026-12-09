#include <math.h>

static const float paper_nits = 150, room_reflect = 0.3f, window_share = 0.7f, sky_tint = 0.3f, exposure = 0.9f;

struct eye {
    float F, c, Nc, FL, n, z, Nbb, D[3], Aw;
};

static const float m16[3][3] = {{0.401288f, 0.650173f, -0.051461f}, {-0.250268f, 1.204414f, 0.045854f}, {-0.002079f, 0.048952f, 0.953127f}};
static const float m16_back[3][3] = {{1.86206786f, -1.01125463f, 0.14918677f}, {0.38752654f, 0.62144744f, -0.00897398f}, {-0.01584150f, -0.03412294f, 1.04996444f}};

static void times(const float m[3][3], const float v[3], float out[3]) {
    for (int i = 0; i < 3; i++) out[i] = m[i][0] * v[0] + m[i][1] * v[1] + m[i][2] * v[2];
}

static float squash(const struct eye *e, float x) {
    float p = powf(e->FL * fabsf(x) / 100, 0.42f);
    return copysignf(400 * p / (p + 27.13f), x) + 0.1f;
}

static float unsquash(const struct eye *e, float x) {
    x -= 0.1f;
    return copysignf(100 / e->FL * powf(27.13f * fabsf(x) / fmaxf(400 - fabsf(x), 1e-6f), 1 / 0.42f), x);
}

static float achromatic(const struct eye *e, const float r[3]) { return (2 * r[0] + r[1] + r[2] / 20 - 0.305f) * e->Nbb; }

static void adapt(struct eye *e, float adapting, const float white[3]) {
    e->F = 1;
    e->c = 0.69f;
    e->Nc = 1;
    float k = 1 / (5 * adapting + 1), k4 = k * k * k * k;
    e->FL = 0.2f * k4 * 5 * adapting + 0.1f * (1 - k4) * (1 - k4) * cbrtf(5 * adapting);
    e->n = 0.2f;
    e->z = 1.48f + sqrtf(e->n);
    e->Nbb = 0.725f * powf(e->n, -0.2f);
    float D = fmaxf(0, fminf(1, e->F * (1 - expf((-adapting - 42) / 92) / 3.6f))), w[3], scaled[3], r[3];
    for (int i = 0; i < 3; i++) scaled[i] = white[i] / white[1] * 100;
    times(m16, scaled, w);
    for (int i = 0; i < 3; i++) {
        e->D[i] = D * 100 / w[i] + 1 - D;
        r[i] = squash(e, e->D[i] * w[i]);
    }
    e->Aw = achromatic(e, r);
}

static void forward(const struct eye *e, const float xyz[3], float out[3]) {
    float c[3], r[3];
    times(m16, xyz, c);
    for (int i = 0; i < 3; i++) r[i] = squash(e, e->D[i] * c[i]);
    float a = r[0] - 12 * r[1] / 11 + r[2] / 11, b = (r[0] + r[1] - 2 * r[2]) / 9, h = atan2f(b, a);
    float et = (cosf(h + 2) + 3.8f) / 4, J = 100 * powf(fmaxf(achromatic(e, r), 0) / e->Aw, e->c * e->z);
    float t = 50000.0f / 13 * e->Nc * e->Nbb * et * hypotf(a, b) / (r[0] + r[1] + 21 * r[2] / 20);
    float C = powf(fmaxf(t, 0), 0.9f) * sqrtf(J / 100) * powf(1.64f - powf(0.29f, e->n), 0.73f);
    out[0] = 4 / e->c * sqrtf(J / 100) * (e->Aw + 4) * powf(e->FL, 0.25f);
    out[1] = C * powf(e->FL, 0.25f);
    out[2] = h;
}

static void backward(const struct eye *e, const float in[3], float xyz[3]) {
    float Q = in[0], h = in[2], J = 100 * powf(Q * e->c / (4 * (e->Aw + 4) * powf(e->FL, 0.25f)), 2), C = in[1] / powf(e->FL, 0.25f);
    float t = powf(C / fmaxf(sqrtf(J / 100) * powf(1.64f - powf(0.29f, e->n), 0.73f), 1e-9f), 1 / 0.9f);
    float et = (cosf(h + 2) + 3.8f) / 4, A = e->Aw * powf(J / 100, 1 / (e->c * e->z));
    float p2 = A / e->Nbb + 0.305f, p3 = 21.0f / 20, s = sinf(h), co = cosf(h), a = 0, b = 0;
    if (t > 1e-9f) {
        float p1 = 50000.0f / 13 * e->Nc * e->Nbb * et / t;
        if (fabsf(s) >= fabsf(co)) {
            b = p2 * (2 + p3) * (460.0f / 1403) / (p1 / s + (2 + p3) * (220.0f / 1403) * (co / s) - 27.0f / 1403 + p3 * 6300.0f / 1403);
            a = b * co / s;
        } else {
            a = p2 * (2 + p3) * (460.0f / 1403) / (p1 / co + (2 + p3) * (220.0f / 1403) - (27.0f / 1403 - p3 * 6300.0f / 1403) * (s / co));
            b = a * s / co;
        }
    }
    float r[3] = {(460 * p2 + 451 * a + 288 * b) / 1403, (460 * p2 - 891 * a - 261 * b) / 1403, (460 * p2 - 220 * a - 6300 * b) / 1403}, c[3];
    for (int i = 0; i < 3; i++) c[i] = unsquash(e, r[i]) / e->D[i];
    times(m16_back, c, xyz);
}

static void to_screen(const float xyz[3], float rgb[3]) {
    static const float m[3][3] = {{3.2406f, -1.5372f, -0.4986f}, {-0.9689f, 1.8758f, 0.0415f}, {0.0557f, -0.2040f, 1.0570f}};
    times(m, xyz, rgb);
}

static void oklab_of(const float rgb[3], float out[3]) {
    float l = cbrtf(fmaxf(0, 0.4122214708f * rgb[0] + 0.5363325363f * rgb[1] + 0.0514459929f * rgb[2]));
    float m = cbrtf(fmaxf(0, 0.2119034982f * rgb[0] + 0.6806995451f * rgb[1] + 0.1073969566f * rgb[2]));
    float s = cbrtf(fmaxf(0, 0.0883024619f * rgb[0] + 0.2817188376f * rgb[1] + 0.6299787005f * rgb[2]));
    out[0] = 0.2104542553f * l + 0.7936177850f * m - 0.0040720468f * s;
    out[1] = 1.9779984951f * l - 2.4285922050f * m + 0.4505937099f * s;
    out[2] = 0.0259040371f * l + 0.7827717662f * m - 0.8086757660f * s;
}

static void appear(const float (*scene)[3], int count, const float (*field)[3], int seen, float lux, float rx, float ry, float (*out)[3]) {
    float room[3] = {rx / ry, 1, (1 - rx - ry) / ry}, sum[3] = {0}, logs = 0;
    for (int i = 0; i < 3; i++) room[i] *= room_reflect * lux / 3.14159265f;
    for (int j = 0; j < seen; j++) {
        logs += logf(fmaxf(field[j][1], 1e-6f));
        for (int i = 0; i < 3; i++) sum[i] += field[j][i];
    }
    float view = expf(logs / seen), total = sum[0] + sum[1] + sum[2], rtotal = room[0] + room[1] + room[2];
    float adapting = expf((1 - window_share) * logf(fmaxf(room[1], 1e-6f)) + window_share * logf(fmaxf(view, 1e-6f))), white[3];
    for (int i = 0; i < 3; i++) white[i] = (1 - sky_tint) * room[i] / rtotal + sky_tint * sum[i] / fmaxf(total, 1e-12f);
    float level = fmaxf(fmaxf(adapting / 0.2f, room[1]), 1e-3f);
    float lift = level / white[1];
    for (int i = 0; i < 3; i++) white[i] *= lift;
    struct eye e;
    adapt(&e, adapting, white);
    float d65[3] = {0.95047f * paper_nits * 100 / level, paper_nits * 100 / level, 1.08883f * paper_nits * 100 / level}, got[3], scaled[3];
    forward(&e, d65, got);
    float paper = got[0], top = 0;
    for (int j = 0; j < seen; j++) {
        for (int i = 0; i < 3; i++) scaled[i] = field[j][i] * 100 / level;
        forward(&e, scaled, got);
        top = fmaxf(top, got[0]);
    }
    float scale = fminf(1, exposure * paper / fmaxf(top, 1e-9f)), knee = 0.8f * paper;
    for (int j = 0; j < count; j++) {
        for (int i = 0; i < 3; i++) scaled[i] = scene[j][i] * 100 / level;
        forward(&e, scaled, got);
        float Q = got[0] * scale, M = got[1] * scale;
        if (Q > knee) {
            float q = knee + (paper - knee) * tanhf((Q - knee) / (paper - knee));
            M *= q / Q;
            Q = q;
        }
        float lo = 0, hi = 1, rgb[3], xyz[3];
        for (int k = 0; k < 24; k++) {
            float mid = (lo + hi) / 2, try_[3] = {Q, M * mid, got[2]};
            backward(&e, try_, xyz);
            to_screen(xyz, rgb);
            if (fminf(rgb[0], fminf(rgb[1], rgb[2])) >= -1e-3f) lo = mid;
            else hi = mid;
        }
        float done[3] = {Q, M * lo, got[2]};
        backward(&e, done, xyz);
        for (int i = 0; i < 3; i++) xyz[i] *= level / 100 / paper_nits;
        to_screen(xyz, rgb);
        oklab_of(rgb, out[j]);
    }
}
