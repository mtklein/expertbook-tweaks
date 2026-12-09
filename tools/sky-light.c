#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { BANDS = 41, HEIGHTS = 256, ANGLES = 3072 };
static const double GROUND = 6371, TOP = 6471, PI = 3.14159265358979323846;
static double haze = 0.15, angstrom = 1.3, keep = 0.92, forward = 0.72, haze_height = 1.5, albedo = 0.12, ozone_du = 300;
static double city_radius = 15, glow_light[BANDS];
static double rayleigh[BANDS], aerosol[BANDS], ozone[BANDS], sunlight[BANDS], most[BANDS];
static float shine[BANDS][HEIGHTS][ANGLES];

static double hmax(double h) { return h < 0 ? 0 : h; }
static double ozone_at(double h) { double t = 1 - fabs(h - 23) / 13; return t > 0 ? t / 13 : 0; }

static void medium(int b, double h, double *air, double *dust, double *lost) {
    h = hmax(h);
    *air = rayleigh[b] * exp(-h / 8.0);
    *dust = aerosol[b] * exp(-h / haze_height) / haze_height;
    *lost = *air + *dust / keep + ozone[b] * ozone_at(h);
}

static double sphere(double px, double py, double pz, double dx, double dy, double dz, double radius, int near) {
    double b = px * dx + py * dy + pz * dz, c = px * px + py * py + pz * pz - radius * radius, q = b * b - c;
    if (q < 0) return -1;
    q = sqrt(q);
    double t = near ? -b - q : -b + q;
    return t;
}

static double depth(int b, double px, double py, double pz, double dx, double dy, double dz) {
    double near = sphere(px, py, pz, dx, dy, dz, GROUND, 1);
    if (near > 1e-9) return INFINITY;
    double far = sphere(px, py, pz, dx, dy, dz, TOP, 0), sum = 0;
    int n = 600;
    for (int i = 0; i < n; i++) {
        double u = (i + 0.5) / n, t = far * u * u, step = far * (2 * u / n);
        double x = px + dx * t, y = py + dy * t, z = pz + dz * t, a, d, l;
        medium(b, sqrt(x * x + y * y + z * z) - GROUND, &a, &d, &l);
        sum += l * step;
    }
    return sum;
}

static double angle_of(int i) { double t = 2.0 * i / (ANGLES - 1) - 1; return copysign(t * t, t) * PI / 2; }
static double height_of(int i) { double t = (double)i / (HEIGHTS - 1); return 100 * t * t; }

static void build(void) {
#pragma omp parallel for collapse(2) schedule(dynamic)
    for (int b = 0; b < BANDS; b++)
        for (int i = 0; i < HEIGHTS; i++)
            for (int j = 0; j < ANGLES; j++) {
                double a = angle_of(j), r = GROUND + fmin(height_of(i), 99.99);
                shine[b][i][j] = (float)fmax(-80, -depth(b, 0, 0, r, cos(a), 0, sin(a)));
            }
}

static double sun_reach(int b, double px, double py, double pz, const double s[3]) {
    double r = sqrt(px * px + py * py + pz * pz), mu = (px * s[0] + py * s[1] + pz * s[2]) / r;
    double a = asin(fmax(-1, fmin(1, mu))) / (PI / 2), t = copysign(sqrt(fabs(a)), a);
    double fj = (t + 1) / 2 * (ANGLES - 1), fi = sqrt(fmax(0, fmin(1, (r - GROUND) / 100))) * (HEIGHTS - 1);
    int i = (int)fi, j = (int)fj;
    if (i >= HEIGHTS - 1) i = HEIGHTS - 2;
    if (j >= ANGLES - 1) j = ANGLES - 2;
    double u = fi - i, v = fj - j;
    return exp((1 - u) * ((1 - v) * shine[b][i][j] + v * shine[b][i][j + 1]) + u * ((1 - v) * shine[b][i + 1][j] + v * shine[b][i + 1][j + 1]));
}

static uint64_t mix64(uint64_t *s) {
    uint64_t z = (*s += 0x9e3779b97f4a7c15ull);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ull;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebull;
    return z ^ (z >> 31);
}
static double uni(uint64_t *s) { return ((mix64(s) >> 11) + 0.5) / 9007199254740992.0; }

static double phase_air(double c) { return 3 / (16 * PI) * (1 + c * c); }
static double phase_dust(double c) { double g = forward; return (1 - g * g) / (4 * PI * pow(1 + g * g - 2 * g * c, 1.5)); }

static void turn(double d[3], double c, double phi) {
    double s = sqrt(fmax(0, 1 - c * c)), u[3], v[3];
    if (fabs(d[2]) < 0.9) { u[0] = -d[1]; u[1] = d[0]; u[2] = 0; } else { u[0] = 0; u[1] = -d[2]; u[2] = d[1]; }
    double n = sqrt(u[0] * u[0] + u[1] * u[1] + u[2] * u[2]);
    for (int k = 0; k < 3; k++) u[k] /= n;
    v[0] = d[1] * u[2] - d[2] * u[1]; v[1] = d[2] * u[0] - d[0] * u[2]; v[2] = d[0] * u[1] - d[1] * u[0];
    for (int k = 0; k < 3; k++) d[k] = c * d[k] + s * (cos(phi) * u[k] + sin(phi) * v[k]);
}

static double radiance(int b, double from, const double view[3], const double s[3], int paths, uint64_t seed) {
    double p0[3] = {0, 0, GROUND + from}, single = 0, seen = 1;
    double far = sphere(p0[0], p0[1], p0[2], view[0], view[1], view[2], TOP, 0), cs = view[0] * s[0] + view[1] * s[1] + view[2] * s[2];
    int n = 4000;
    for (int i = 0; i < n; i++) {
        double u = (i + 0.5) / n, t = far * u * u * u, step = far * 3 * u * u / n;
        double x = p0[0] + view[0] * t, y = p0[1] + view[1] * t, z = p0[2] + view[2] * t, a, d, l;
        medium(b, sqrt(x * x + y * y + z * z) - GROUND, &a, &d, &l);
        double part = exp(-l * step);
        single += seen * (1 - part) / l * (a * phase_air(cs) + d * phase_dust(cs)) * sun_reach(b, x, y, z, s);
        seen *= part;
    }
    double extra = 0;
    uint64_t rng = seed;
    for (int k = 0; k < paths; k++) {
        double p[3] = {p0[0], p0[1], p0[2]}, d[3] = {view[0], view[1], view[2]}, w = 1;
        for (int bounce = 0; bounce < 40; bounce++) {
            double ground = sphere(p[0], p[1], p[2], d[0], d[1], d[2], GROUND, 1);
            double top = sphere(p[0], p[1], p[2], d[0], d[1], d[2], TOP, 0);
            double end = ground > 1e-7 ? ground : top, t = 0, a = 0, dd = 0, l = 0;
            int hit = 0;
            for (;;) {
                t -= log(uni(&rng)) / most[b];
                if (t >= end) break;
                double x = p[0] + d[0] * t, y = p[1] + d[1] * t, z = p[2] + d[2] * t;
                medium(b, sqrt(x * x + y * y + z * z) - GROUND, &a, &dd, &l);
                if (uni(&rng) * most[b] < l) { hit = 1; break; }
            }
            if (!hit && !(ground > 1e-7)) break;
            if (!hit) {
                for (int c = 0; c < 3; c++) p[c] += d[c] * ground;
                double r = sqrt(p[0] * p[0] + p[1] * p[1] + p[2] * p[2]), nn[3] = {p[0] / r, p[1] / r, p[2] / r};
                for (int c = 0; c < 3; c++) p[c] = nn[c] * (GROUND + 1e-6);
                double cos_sun = nn[0] * s[0] + nn[1] * s[1] + nn[2] * s[2];
                if (cos_sun > 0) extra += w * albedo / PI * cos_sun * sun_reach(b, p[0], p[1], p[2], s);
                w *= albedo;
                double c = sqrt(uni(&rng));
                memcpy(d, nn, sizeof d);
                turn(d, c, 2 * PI * uni(&rng));
            } else {
                for (int c = 0; c < 3; c++) p[c] += d[c] * t;
                double scatter = a + dd;
                w *= scatter / l;
                double cosv = d[0] * s[0] + d[1] * s[1] + d[2] * s[2];
                if (bounce > 0) extra += w * (a * phase_air(cosv) + dd * phase_dust(cosv)) / scatter * sun_reach(b, p[0], p[1], p[2], s);
                double c;
                if (uni(&rng) * scatter < a) {
                    for (;;) { c = 2 * uni(&rng) - 1; if (uni(&rng) * 2 < 1 + c * c) break; }
                } else {
                    double g = forward, q = (1 - g * g) / (1 - g + 2 * g * uni(&rng));
                    c = (1 + g * g - q * q) / (2 * g);
                }
                turn(d, c, 2 * PI * uni(&rng));
            }
            if (bounce > 3) { if (uni(&rng) > 0.75) break; w /= 0.75; }
        }
    }
    return sunlight[b] * (single + extra / paths);
}

static double through(int b, const double p[3], const double q[3]) {
    double d[3] = {q[0] - p[0], q[1] - p[1], q[2] - p[2]}, sum = 0;
    int n = 24;
    for (int i = 0; i < n; i++) {
        double u = (i + 0.5) / n, x = p[0] + d[0] * u, y = p[1] + d[1] * u, z = p[2] + d[2] * u, a, dd, l;
        medium(b, sqrt(x * x + y * y + z * z) - GROUND, &a, &dd, &l);
        sum += l;
    }
    return exp(-sum * sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]) / n);
}

static double city_toward(int b, const double p[3], uint64_t *rng, double toward[3]) {
    double r = city_radius * sqrt(uni(rng)), t = 2 * PI * uni(rng), g[3] = {r * cos(t), r * sin(t), GROUND};
    double n = sqrt(g[0] * g[0] + g[1] * g[1] + g[2] * g[2]);
    for (int k = 0; k < 3; k++) g[k] *= GROUND / n;
    double d[3] = {p[0] - g[0], p[1] - g[1], p[2] - g[2]}, dist = sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]);
    double up = (d[0] * g[0] + d[1] * g[1] + d[2] * g[2]) / (dist * GROUND);
    if (up <= 0) return 0;
    for (int k = 0; k < 3; k++) toward[k] = -d[k] / dist;
    double shine = glow_light[b] / PI * (0.8 + 0.6 * (1 - up));
    return shine * up * PI * city_radius * city_radius / (dist * dist) * through(b, g, p);
}

static double glow(int b, const double view[3], int paths, uint64_t seed) {
    double total = 0;
    uint64_t rng = seed;
    for (int k = 0; k < paths; k++) {
        double p[3] = {0, 0, GROUND + 0.05}, d[3] = {view[0], view[1], view[2]}, w = 1;
        for (int bounce = 0; bounce < 30; bounce++) {
            double ground = sphere(p[0], p[1], p[2], d[0], d[1], d[2], GROUND, 1);
            double top = sphere(p[0], p[1], p[2], d[0], d[1], d[2], TOP, 0);
            double end = ground > 1e-7 ? ground : top, t = 0, a = 0, dd = 0, l = 0;
            int hit = 0;
            for (;;) {
                t -= log(uni(&rng)) / most[b];
                if (t >= end) break;
                double x = p[0] + d[0] * t, y = p[1] + d[1] * t, z = p[2] + d[2] * t;
                medium(b, sqrt(x * x + y * y + z * z) - GROUND, &a, &dd, &l);
                if (uni(&rng) * most[b] < l) { hit = 1; break; }
            }
            if (!hit && !(ground > 1e-7)) break;
            if (!hit) {
                for (int c = 0; c < 3; c++) p[c] += d[c] * ground;
                double r = sqrt(p[0] * p[0] + p[1] * p[1] + p[2] * p[2]), nn[3] = {p[0] / r, p[1] / r, p[2] / r};
                for (int c = 0; c < 3; c++) p[c] = nn[c] * (GROUND + 1e-6);
                w *= albedo;
                memcpy(d, nn, sizeof d);
                turn(d, sqrt(uni(&rng)), 2 * PI * uni(&rng));
            } else {
                for (int c = 0; c < 3; c++) p[c] += d[c] * t;
                double scatter = a + dd;
                w *= scatter / l;
                double g[3], light = city_toward(b, p, &rng, g);
                if (light > 0) {
                    double cosv = d[0] * g[0] + d[1] * g[1] + d[2] * g[2];
                    total += w * (a * phase_air(cosv) + dd * phase_dust(cosv)) / scatter * light;
                }
                double c;
                if (uni(&rng) * scatter < a) {
                    for (;;) { c = 2 * uni(&rng) - 1; if (uni(&rng) * 2 < 1 + c * c) break; }
                } else {
                    double gg = forward, q = (1 - gg * gg) / (1 - gg + 2 * gg * uni(&rng));
                    c = (1 + gg * gg - q * q) / (2 * gg);
                }
                turn(d, c, 2 * PI * uni(&rng));
            }
            if (bounce > 3) { if (uni(&rng) > 0.75) break; w /= 0.75; }
        }
    }
    return total / paths;
}

static double glow_on_cloud(int b, double height) {
    double sum = 0, p[3] = {0, 0, GROUND + height}, g[3];
    uint64_t rng = 0x5151ull + b;
    int n = 4000;
    for (int k = 0; k < n; k++) sum += city_toward(b, p, &rng, g);
    return sum / n;
}

static int table(const char *folder, const char *name, int column, int skip, double *out) {
    char path[1024], line[512];
    snprintf(path, sizeof path, "%s/%s", folder, name);
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    double sum[BANDS] = {0};
    int count[BANDS] = {0};
    for (int n = 0; fgets(line, sizeof line, f); n++) {
        if (n < skip) continue;
        double v[4] = {0};
        char *p = line;
        for (int k = 0; k < 4 && *p; k++) {
            v[k] = strtod(p, &p);
            while (*p == ',' || *p == ' ') p++;
        }
        int b = (int)lround((v[0] - 380) / 10);
        if (b < 0 || b >= BANDS || fabs(v[0] - (380 + 10 * b)) > 5) continue;
        sum[b] += v[column];
        count[b]++;
    }
    fclose(f);
    for (int b = 0; b < BANDS; b++) {
        if (!count[b]) return 0;
        out[b] = sum[b] / count[b];
    }
    return 1;
}

int main(int argc, char **argv) {
    int paths = 400;
    const char *folder = ".";
    for (int i = 1; i + 1 < argc; i += 2) {
        double v = atof(argv[i + 1]);
        if (!strcmp(argv[i], "haze")) haze = v;
        else if (!strcmp(argv[i], "angstrom")) angstrom = v;
        else if (!strcmp(argv[i], "keep")) keep = v;
        else if (!strcmp(argv[i], "forward")) forward = v;
        else if (!strcmp(argv[i], "haze-height")) haze_height = v;
        else if (!strcmp(argv[i], "albedo")) albedo = v;
        else if (!strcmp(argv[i], "ozone")) ozone_du = v;
        else if (!strcmp(argv[i], "paths")) paths = (int)v;
        else if (!strcmp(argv[i], "city")) city_radius = v;
        else if (!strcmp(argv[i], "data")) folder = argv[i + 1];
    }
    static const double o3[] = {0.01, 0.04, 0.13, 0.36, 0.7, 1.2, 1.8, 2.9, 3.9, 4.6, 5.1, 3.9, 2.9, 2.1, 1.4, 0.9, 0.6, 0.4, 0.3, 0.2};
    double cmf[BANDS][4], column[BANDS], solar[BANDS];
    for (int k = 0; k < 3; k++) {
        if (!table(folder, "CIE_xyz_1931_2deg.csv", k + 1, 0, column)) { fprintf(stderr, "need CIE_xyz_1931_2deg.csv in %s\n", folder); return 1; }
        for (int b = 0; b < BANDS; b++) cmf[b][k] = column[b];
    }
    if (!table(folder, "CIE_sle_scotopic.csv", 1, 0, column) || !table(folder, "ASTMG173.csv", 1, 2, solar)) { fprintf(stderr, "need CIE_sle_scotopic.csv and ASTMG173.csv in %s\n", folder); return 1; }
    for (int b = 0; b < BANDS; b++) cmf[b][3] = column[b] * 1700.0 / 683.0;
    for (int b = 0; b < BANDS; b++) {
        double w = 380 + 10 * b;
        rayleigh[b] = 1.16e-2 * pow(550 / w, 4.08);
        aerosol[b] = haze * keep * pow(550 / w, angstrom);
        double f = (w - 400) / 20;
        int k = (int)floor(f);
        double o = w < 400 ? o3[0] : k >= 19 ? o3[19] : o3[k] + (o3[k + 1] - o3[k]) * (f - k);
        ozone[b] = 8.07e18 * ozone_du / 300 * o * 1e-21;
        sunlight[b] = solar[b];
        glow_light[b] = 0.5 * (0.4 * exp(-0.5 * pow((w - 452) / 11.0, 2)) + exp(-0.5 * pow((w - 590) / 60.0, 2)))
                      + 0.5 * (exp(-0.5 * pow((w - 597) / 12.0, 2)) + 0.4 * exp(-0.5 * pow((w - 569) / 6.0, 2)) + 0.15 * exp(-0.5 * pow((w - 498) / 5.0, 2)));
        medium(b, 0, &f, &o, &most[b]);
        most[b] = rayleigh[b] + aerosol[b] / haze_height / keep + ozone[b] / 13 + 1e-9;
    }
    build();
    static const double suns[] = {-18, -15, -12, -10, -9, -8, -7, -6, -5.5, -5, -4.5, -4, -3.5, -3, -2, -1.5, -1, -0.5, 0, 1, 2, 3, 4, 6, 8, 11, 15, 20, 30, 45, 60, 90};
    enum { SUNS = sizeof suns / sizeof *suns, SIDES = 5, ROWS = 16 };
    static double out[SUNS][SIDES][ROWS][BANDS];
#pragma omp parallel for collapse(4) schedule(dynamic)
    for (int i = 0; i < SUNS; i++)
        for (int w = 0; w < SIDES; w++)
            for (int r = 0; r < ROWS; r++)
                for (int b = 0; b < BANDS; b++) {
                    double e = suns[i] * PI / 180, a = (1.5 + 48.5 * pow(r / 15.0, 1.7)) * PI / 180, side = w * PI / (SIDES - 1);
                    double s[3] = {cos(e), 0, sin(e)}, v[3] = {cos(a) * cos(side), cos(a) * sin(side), sin(a)};
                    out[i][w][r][b] = radiance(b, 0.05, v, s, suns[i] < -3 ? paths * 100 : paths * (suns[i] < 2 ? 8 : 1), 0x1234567ull * (i * SIDES + w + 1));
                }
    static double light[SUNS][4][BANDS];
    enum { AROUND = 48 };
#pragma omp parallel for collapse(2) schedule(dynamic)
    for (int i = 0; i < SUNS; i++)
        for (int b = 0; b < BANDS; b++) {
            double e = suns[i] * PI / 180, s[3] = {cos(e), 0, sin(e)}, high = GROUND + 2.0;
            light[i][0][b] = sunlight[b] * sun_reach(b, 0, 0, high, s);
            light[i][3][b] = sunlight[b] * sun_reach(b, 0, 0, GROUND + 6.0, s);
            for (int w = 0; w < 2; w++) {
                double sum = 0;
                for (int k = 0; k < AROUND; k++) {
                    double u = (k + 0.5) / AROUND, c = sqrt(u), phi = k * 2.39996323, z = c, h = sqrt(1 - z * z);
                    double v[3] = {h * cos(phi), h * sin(phi), w ? -z : z};
                    sum += radiance(b, w ? 2.0 : 0.05, v, s, suns[i] < -3 ? paths : paths / 4 + 1, 0x9876543ull * (i * BANDS * 2 + b * 2 + w + 1) + k * 7919);
                }
                light[i][1 + w][b] = PI * sum / AROUND;
            }
        }
    for (int i = 0; i < SUNS; i++)
        for (int w = 0; w < SIDES; w++)
            for (int r = 0; r < ROWS; r++) {
                double c[4] = {0};
                for (int b = 0; b < BANDS; b++)
                    for (int k = 0; k < 4; k++) c[k] += out[i][w][r][b] * cmf[b][k] * 10 * 683;
                printf("%g %d %.6g %.6g %.6g %.6g\n", suns[i], w * ROWS + r, c[0], c[1], c[2], c[3]);
            }
    double lumens = 0;
    for (int b = 0; b < BANDS; b++) lumens += glow_light[b] * cmf[b][1] * 10 * 683;
    for (int b = 0; b < BANDS; b++) glow_light[b] /= lumens;
    static double night[ROWS + 1][BANDS];
#pragma omp parallel for collapse(2) schedule(dynamic)
    for (int r = 0; r <= ROWS; r++)
        for (int b = 0; b < BANDS; b++) {
            double a = (1.5 + 48.5 * pow(r / 15.0, 1.7)) * PI / 180, v[3] = {cos(a), 0, sin(a)};
            night[r][b] = r < ROWS ? glow(b, v, paths * 40, 0x777ull) : glow_on_cloud(b, 2.0);
        }
    for (int r = 0; r <= ROWS; r++) {
        double c[4] = {0};
        for (int b = 0; b < BANDS; b++)
            for (int k = 0; k < 4; k++) c[k] += night[r][b] * cmf[b][k] * 10 * 683;
        printf("0 %d %.6g %.6g %.6g %.6g\n", 200 + r, c[0], c[1], c[2], c[3]);
    }
    for (int i = 0; i < SUNS; i++)
        for (int w = 0; w < 4; w++) {
            double c[4] = {0};
            for (int b = 0; b < BANDS; b++)
                for (int k = 0; k < 4; k++) c[k] += light[i][w][b] * cmf[b][k] * 10 * 683;
            printf("%g %d %.6g %.6g %.6g %.6g\n", suns[i], 100 + w, c[0], c[1], c[2], c[3]);
        }
    return 0;
}
