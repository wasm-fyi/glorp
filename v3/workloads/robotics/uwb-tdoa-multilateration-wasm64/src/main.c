#include "tdoa.h"
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static void build_warehouse_anchors(AnchorTable *table) {
    /* 8 non-coplanar UWB anchors mounted across a 24m x 16m x 6m indoor robotics bay */
    static const double coords[8][3] = {
        {  0.0,  0.0, 5.4 },
        { 24.0,  0.0, 2.2 },
        { 24.0, 16.0, 5.6 },
        {  0.0, 16.0, 2.4 },
        { 12.0,  0.5, 1.8 },
        { 23.5,  8.0, 5.2 },
        { 12.0, 15.5, 1.9 },
        {  0.5,  8.0, 5.5 }
    };
    table->count = 8;
    for (int i = 0; i < 8; i++) {
        table->anchors[i].x = coords[i][0];
        table->anchors[i].y = coords[i][1];
        table->anchors[i].z = coords[i][2];
        table->anchors[i].clock_bias_m = 0.0;
    }
}

static void simulate_tdoa_measurements(
    const AnchorTable *table,
    double tx, double ty, double tz,
    double *ranges_m,
    uint64_t *rng,
    int inject_nlos_idx,
    double nlos_bias_m,
    double noise_sigma_m
) {
    double dx0 = tx - table->anchors[0].x;
    double dy0 = ty - table->anchors[0].y;
    double dz0 = tz - table->anchors[0].z;
    double d0 = sqrt(dx0 * dx0 + dy0 * dy0 + dz0 * dz0);

    for (int i = 0; i < table->count; i++) {
        double dx = tx - table->anchors[i].x;
        double dy = ty - table->anchors[i].y;
        double dz = tz - table->anchors[i].z;
        double di = sqrt(dx * dx + dy * dy + dz * dz);

        /* Deterministic pseudo-Gaussian jitter via sum of 4 uniform draws */
        double jitter = 0.0;
        if (noise_sigma_m > 0.0) {
            double u = 0.0;
            for (int k = 0; k < 4; k++) {
                uint64_t r = glorp_splitmix64(rng);
                u += ((double)(r >> 11) * (1.0 / 9007199254740992.0)) - 0.5;
            }
            jitter = u * noise_sigma_m * 1.7320508;
        }
        double nlos = (i == inject_nlos_idx) ? nlos_bias_m : 0.0;
        double dt_sec = ((di - d0) + jitter + nlos) / SPEED_OF_LIGHT;
        ranges_m[i] = SPEED_OF_LIGHT * dt_sec;
    }
}

static int verify_noiseless_tdoa(const AnchorTable *table) {
    static const double pts[4][3] = {
        { 11.4,  7.8, 2.3 },
        {  4.2, 12.1, 1.1 },
        { 19.6,  3.7, 3.8 },
        {  8.0,  8.0, 4.1 }
    };
    const int idx4[4] = { 0, 1, 2, 3 };
    double *ranges = (double *)glorp_calloc((size_t)table->count, sizeof(double));
    uint64_t dummy_rng = 1ULL;

    for (int p = 0; p < 4; p++) {
        simulate_tdoa_measurements(table, pts[p][0], pts[p][1], pts[p][2], ranges, &dummy_rng, -1, 0.0, 0.0);
        TdoaSolution sol;
        if (!bancroft_init_tdoa(table, ranges, idx4, &sol)) return 0;
        if (!gauss_newton_tdoa(table, ranges, 0.0, &sol)) return 0;

        double err = sqrt(
            (sol.x - pts[p][0]) * (sol.x - pts[p][0]) +
            (sol.y - pts[p][1]) * (sol.y - pts[p][1]) +
            (sol.z - pts[p][2]) * (sol.z - pts[p][2])
        );
        if (err > 1e-6) return 0;
    }
    return 1;
}

static int64_t qf64(double v, double scale) {
    if (v > 1e6) v = 1e6;
    if (v < -1e6) v = -1e6;
    double s = v * scale;
    return (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    AnchorTable table;
    build_warehouse_anchors(&table);

    if (!verify_noiseless_tdoa(&table)) {
        return 0xDEAD000100000001ULL;
    }

    double *ranges = (double *)glorp_calloc((size_t)table.count, sizeof(double));
    if (!ranges) return 0xDEAD000200000001ULL;

    XXH64_state_t *hasher = (XXH64_state_t *)glorp_malloc(sizeof(XXH64_state_t));
    if (!hasher) return 0xDEAD000200000002ULL;
    XXH64_reset(hasher, 0x55574254444F4131ULL);

    uint64_t rng = 0x243F6A8885A308D3ULL;
    const int idx4[4] = { 0, 1, 2, 3 };
    const int steps = 160;
    double err_sq_sum = 0.0;

    TdoaSolution prev = { 12.0, 8.0, 2.5, 10.0, 0.0, 0, 1 };

    for (int k = 0; k < steps; k++) {
        double u = (double)k / (double)steps;
        double ang = 2.0 * M_PI * u * 2.0;
        /* Smooth 3D figure-8 drone flight inside the warehouse bay */
        double tx = 12.0 + 7.5 * sin(ang);
        double ty = 8.0 + 4.8 * sin(2.0 * ang);
        double tz = 2.8 + 1.1 * cos(3.0 * ang);

        /* Inject periodic NLOS multipath spike (+2.2 m) on anchor (k % 7 + 1) every 11th step */
        int nlos_idx = (k % 11 == 0) ? (1 + (k % 7)) : -1;
        simulate_tdoa_measurements(&table, tx, ty, tz, ranges, &rng, nlos_idx, 2.2, 0.045);

        TdoaSolution sol;
        if ((k % 16 == 0) || !prev.valid) {
            if (!bancroft_init_tdoa(&table, ranges, idx4, &sol)) {
                sol = prev;
            }
        } else {
            sol = prev;
        }

        if (!gauss_newton_tdoa(&table, ranges, 0.25, &sol)) {
            return 0xDEAD000300000000ULL | (uint64_t)k;
        }
        prev = sol;

        double ex = sol.x - tx;
        double ey = sol.y - ty;
        double ez = sol.z - tz;
        err_sq_sum += ex * ex + ey * ey + ez * ez;

        int64_t rec[4] = {
            qf64(sol.x, 65536.0),
            qf64(sol.y, 65536.0),
            qf64(sol.z, 65536.0),
            qf64(sol.rms_residual_m, 65536.0)
        };
        XXH64_update(hasher, rec, sizeof(rec));
    }

    double rmse = sqrt(err_sq_sum / (double)steps);
    if (rmse > 0.35) {
        return 0xDEAD000400000000ULL;
    }

    return (uint64_t)XXH64_digest(hasher);
}
