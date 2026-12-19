#include "stars.h"

enum { PLANETS = 5 };

struct point {
    float x, y, magnitude, tint;
};

static struct point points[STARS + PLANETS];
static int shown;
static float dark, galaxy[9], galaxy_light;
static struct {
    float x, y, sun[3], north[2], strength, light;
} moon;

struct frame {
    double lat, lst, aspect;
};

static const double turn = 3.14159265358979323846 / 180;

static void horizon(const struct frame *f, double ra, double dec, double v[3]) {
    double h = f->lst - ra;
    v[0] = -cos(dec) * sin(h);
    v[1] = sin(dec) * cos(f->lat) - cos(dec) * cos(h) * sin(f->lat);
    v[2] = sin(dec) * sin(f->lat) + cos(dec) * cos(h) * cos(f->lat);
}

static void equator(double lon, double lat, double *ra, double *dec) {
    const double tilt = 23.437 * turn;
    *ra = atan2(sin(lon) * cos(tilt) - tan(lat) * sin(tilt), cos(lon));
    *dec = asin(sin(lat) * cos(tilt) + cos(lat) * sin(tilt) * sin(lon));
}

static int project(const struct frame *f, const double v[3], float *x, float *y) {
    const double facing = 135 * turn, up = 35 * turn, reach = 2 * tan(up / 2);
    double ahead = v[0] * sin(facing) + v[1] * cos(facing), right = v[0] * cos(facing) - v[1] * sin(facing);
    double depth = ahead * cos(up) + v[2] * sin(up), rise = v[2] * cos(up) - ahead * sin(up);
    if (depth < -0.5) return 0;
    *x = (float)(2 * right / (1 + depth) / reach / f->aspect);
    *y = (float)(2 * rise / (1 + depth) / reach);
    return 1;
}

static void orbit(int body, double century, double v[3]) {
    static const double at[6][6] = {
        {1.00000261, 0.01671123, -0.00001531, 100.46457166, 102.93768193, 0},
        {0.38709927, 0.20563593, 7.00497902, 252.25032350, 77.45779628, 48.33076593},
        {0.72333566, 0.00677672, 3.39467605, 181.97909950, 131.60246718, 76.67984255},
        {1.52371034, 0.09339410, 1.84969142, -4.55343205, -23.94362959, 49.55953891},
        {5.20288700, 0.04838624, 1.30439695, 34.39644051, 14.72847983, 100.47390909},
        {9.53667594, 0.05386179, 2.48599187, 49.95424423, 92.59887831, 113.66242448}};
    static const double drift[6][6] = {
        {0.00000562, -0.00004392, -0.01294668, 35999.37244981, 0.32327364, 0},
        {0.00000037, 0.00001906, -0.00594749, 149472.67411175, 0.16047689, -0.12534081},
        {0.00000390, -0.00004107, -0.00078890, 58517.81538729, 0.00268329, -0.27769418},
        {0.00001847, 0.00007882, -0.00813131, 19140.30268499, 0.44441088, -0.29257343},
        {-0.00011607, -0.00013253, -0.00183714, 3034.74612775, 0.21252668, 0.20469106},
        {-0.00125060, -0.00050991, 0.00193609, 1222.49362201, -0.41897216, -0.28867794}};
    double e[6];
    for (int i = 0; i < 6; i++) e[i] = at[body][i] + drift[body][i] * century;
    double mean = fmod(e[3] - e[4], 360) * turn, odd = mean;
    for (int i = 0; i < 8; i++) odd -= (odd - e[1] * sin(odd) - mean) / (1 - e[1] * cos(odd));
    double p = e[0] * (cos(odd) - e[1]), q = e[0] * sqrt(1 - e[1] * e[1]) * sin(odd);
    double w = (e[4] - e[5]) * turn, node = e[5] * turn, tilt = e[2] * turn;
    double a = p * cos(w) - q * sin(w), b = p * sin(w) + q * cos(w);
    v[0] = a * cos(node) - b * sin(node) * cos(tilt);
    v[1] = a * sin(node) + b * cos(node) * cos(tilt);
    v[2] = b * sin(tilt);
}

static void add(const struct frame *f, double ra, double dec, float magnitude, float tint, float limit) {
    double v[3];
    horizon(f, ra, dec, v);
    if (v[2] < 0.02) return;
    magnitude += (float)((0.25 - 0.13 * dark) * (1 / (v[2] + 0.05) - 0.95));
    struct point p = {.magnitude = limit - magnitude, .tint = tint};
    if (p.magnitude <= 0 || !project(f, v, &p.x, &p.y) || fabsf(p.x) > 1 || fabsf(p.y) > 1) return;
    points[shown++] = p;
}

static void seen(const struct frame *f, double ra, double dec, double out[3]) {
    const double facing = 135 * turn, up = 35 * turn;
    double v[3];
    horizon(f, ra, dec, v);
    double ahead = v[0] * sin(facing) + v[1] * cos(facing);
    out[0] = v[0] * cos(facing) - v[1] * sin(facing);
    out[1] = v[2] * cos(up) - ahead * sin(up);
    out[2] = ahead * cos(up) + v[2] * sin(up);
}

static void milky_way(const struct frame *f, float light) {
    double centre[3], pole[3];
    seen(f, 266.40499 * turn, -28.93617 * turn, centre);
    seen(f, 192.85948 * turn, 27.12825 * turn, pole);
    double across[3] = {pole[1] * centre[2] - pole[2] * centre[1], pole[2] * centre[0] - pole[0] * centre[2], pole[0] * centre[1] - pole[1] * centre[0]};
    for (int i = 0; i < 3; i++) {
        galaxy[i * 3] = (float)centre[i];
        galaxy[i * 3 + 1] = (float)across[i];
        galaxy[i * 3 + 2] = (float)pole[i];
    }
    galaxy_light = light;
}

static void heavens(double when, double lat, double lon, float sun, float aspect) {
    double day = when / 86400 - 10957.5, century = day / 36525;
    struct frame f = {lat * turn, fmod(280.46061837 + 360.98564736629 * day + lon, 360) * turn, aspect};
    double g = (357.528 + 0.9856003 * day) * turn, sun_lon = (280.460 + 0.9856474 * day + 1.915 * sin(g) + 0.020 * sin(2 * g)) * turn;
#define S(a, b) sin(fmod((a) + (b) * century, 360) * turn)
    double moon_lon = (218.32 + fmod(481267.881 * century, 360) + 6.29 * S(135.0, 477198.87) - 1.27 * S(259.3, -413335.36) + 0.66 * S(235.7, 890534.22) +
                       0.21 * S(269.9, 954397.74) - 0.19 * S(357.5, 35999.05) - 0.11 * S(186.5, 966404.03)) * turn;
    double moon_lat = (5.13 * S(93.3, 483202.02) + 0.28 * S(228.2, 960400.89) - 0.28 * S(318.3, 6003.15) - 0.17 * S(217.6, -407332.21)) * turn;
#undef S
    double ra, dec, m[3], s[3], n[3];
    equator(sun_lon, 0, &ra, &dec);
    horizon(&f, ra, dec, s);
    sun_bearing = (float)(atan2(s[0], s[1]) / turn);
    equator(moon_lon, moon_lat, &ra, &dec);
    horizon(&f, ra, dec, m);
    horizon(&f, ra, dec + 0.01, n);
    double apart = m[0] * s[0] + m[1] * s[1] + m[2] * s[2];
    m[2] -= 0.0166;
    n[2] -= 0.0166;
    double size = sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]), part = (1 - apart) / 2;
    double night = fmax(0, fmin(1, (-2 - sun) / 8));
    for (int i = 0; i < 3; i++) m[i] /= size;
    moon.strength = 0;
    moon.light = (float)(night * pow(part, 2) * fmax(0, fmin(1, m[2] * 2.5)));
    float ax, ay, toward[3];
    double step[3];
    for (int i = 0; i < 3; i++) step[i] = m[i] + 0.01 * (s[i] - apart * m[i]);
    if (m[2] > -0.02 && project(&f, m, &moon.x, &moon.y) && project(&f, step, &ax, &ay) && fabsf(moon.x) < 1.1f && fabsf(moon.y) < 1.1f) {
        float dx = (ax - moon.x) * aspect, dy = ay - moon.y, d = fmaxf(hypotf(dx, dy), 1e-6f), wide = (float)sqrt(fmax(0, 1 - apart * apart));
        toward[0] = dx / d * wide;
        toward[1] = dy / d * wide;
        toward[2] = (float)-apart;
        memcpy(moon.sun, toward, sizeof toward);
        project(&f, n, &ax, &ay);
        dx = (ax - moon.x) * aspect;
        dy = ay - moon.y;
        d = fmaxf(hypotf(dx, dy), 1e-6f);
        moon.north[0] = dx / d;
        moon.north[1] = dy / d;
        moon.strength = (float)((0.20 + 0.58 * night) * fmax(0, fmin(1, (m[2] + 0.02) * 12)));
    }
    shown = 0;
    galaxy_light = 0;
    static const float suns[] = {-18, -14, -11, -8, -6, -4, -1}, faintest[] = {3.6f, 3.4f, 2.7f, 1.4f, 0.0f, -2.0f, -5.0f};
    if (sun >= -1) return;
    int i = 5;
    while (i > 0 && sun < suns[i]) i--;
    float k = fmaxf(0, fminf(1, (sun - suns[i]) / (suns[i + 1] - suns[i])));
    float deep = dark * fmaxf(0, fminf(1, (-10 - sun) / 8));
    float limit = faintest[i] + (faintest[i + 1] - faintest[i]) * k + 2.9f * deep - (0.8f + 1.7f * dark) * moon.light;
    milky_way(&f, deep * (1 - 0.8f * fminf(1, moon.light)));
    for (int j = 0; j < STARS && stars[j].magnitude < limit; j++) add(&f, stars[j].ra, stars[j].dec, stars[j].magnitude, stars[j].tint, limit);
    static const float base[] = {-0.4f, -4.4f, -1.5f, -9.4f, -8.9f}, fade[] = {0.03f, 0.013f, 0.016f, 0.005f, 0.044f}, tint[] = {0.9f, 0.6f, 1.6f, 0.7f, 1.0f};
    double earth[3];
    orbit(0, century, earth);
    for (int p = 0; p < PLANETS; p++) {
        double v[3], from[3];
        orbit(p + 1, century, v);
        for (int c = 0; c < 3; c++) from[c] = v[c] - earth[c];
        double r = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]), away = sqrt(from[0] * from[0] + from[1] * from[1] + from[2] * from[2]);
        double phase = acos(fmax(-1, fmin(1, (v[0] * from[0] + v[1] * from[1] + v[2] * from[2]) / r / away))) / turn;
        equator(atan2(from[1], from[0]) + 0.0139697 * 100 * century * turn, asin(from[2] / away), &ra, &dec);
        add(&f, ra, dec, base[p] + (float)(5 * log10(r * away) + fade[p] * phase), tint[p], limit);
    }
}
