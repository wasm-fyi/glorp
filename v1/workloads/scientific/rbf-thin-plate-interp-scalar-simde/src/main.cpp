#include "tps.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

namespace {

static double halton_coord(uint32_t idx, uint32_t base) {
    double f = 1.0;
    double r = 0.0;
    uint32_t i = idx;
    double inv_b = 1.0 / static_cast<double>(base);
    while (i > 0) {
        f *= inv_b;
        uint32_t q = i / base;
        uint32_t rem = i - q * base;
        r += f * static_cast<double>(rem);
        i = q;
    }
    return r;
}

/* Synthetic geophysical DEM elevation: caldera cone + tectonic fault ridge + undulating valley */
static double geophysical_terrain(double x, double y) {
    double dx1 = x - 0.35;
    double dy1 = y - 0.42;
    double r1 = sqrt(dx1 * dx1 + dy1 * dy1);
    double caldera = 420.0 * exp(-18.0 * r1 * r1) - 140.0 * exp(-85.0 * r1 * r1);

    double ridge_d = (0.7 * x - 0.5 * y + 0.12);
    double ridge = 260.0 * exp(-22.0 * ridge_d * ridge_d);

    double undulation = 85.0 * sin(4.2 * x) * cos(3.7 * y) + 120.0 * x - 65.0 * y + 510.0;
    return caldera + ridge + undulation;
}

static uint64_t quantize_double(double v, double scale) {
    double s = v * scale;
    if (s > 9.0e15) s = 9.0e15;
    if (s < -9.0e15) s = -9.0e15;
    int64_t r = static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
    return static_cast<uint64_t>(r);
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    /* 1. Exact linear-plane reproduction invariant check (polynomial tail precision) */
    {
        constexpr int32_t N_LIN = 24;
        tps::Site lin_sites[N_LIN];
        for (int32_t i = 0; i < N_LIN; i++) {
            double x = halton_coord(static_cast<uint32_t>(i + 1), 2);
            double y = halton_coord(static_cast<uint32_t>(i + 1), 3);
            lin_sites[i] = { x, y, 12.5 + 3.75 * x - 8.25 * y };
        }
        tps::TpsModel lin_model = tps::fit_tps(lin_sites, N_LIN, 0.0);
        if (lin_model.solve_residual_inf > 1e-9) return 0xDEAD0001ULL;
        if (fabs(lin_model.bending_energy) > 1e-10) return 0xDEAD0002ULL;
        double probe = tps::eval_tps_point(lin_model, 0.63, 0.29);
        double exact = 12.5 + 3.75 * 0.63 - 8.25 * 0.29;
        if (fabs(probe - exact) > 1e-9) return 0xDEAD0003ULL;
    }

    glorp_heap_reset();

    /* 2. Scattered 2D geophysical elevation survey (N = 144 scattered stations) */
    constexpr int32_t N_SITES = 144;
    tps::Site *sites = static_cast<tps::Site *>(glorp_malloc(N_SITES * sizeof(tps::Site)));
    for (int32_t i = 0; i < N_SITES; i++) {
        double x = 0.04 + 0.92 * halton_coord(static_cast<uint32_t>(i + 1), 2);
        double y = 0.04 + 0.92 * halton_coord(static_cast<uint32_t>(i + 1), 3);
        /* Deterministic survey elevation + micro-topographic noise */
        double micro = 1.8 * sin(17.0 * x + 23.0 * y);
        sites[i] = { x, y, geophysical_terrain(x, y) + micro };
    }

    /* Exact interpolating TPS (lambda = 0.0) */
    tps::TpsModel exact_tps = tps::fit_tps(sites, N_SITES, 0.0);
    if (exact_tps.solve_residual_inf > 1e-6) return 0xDEAD0004ULL;

    /* Verify zero interpolation error at all 144 training stations */
    for (int32_t i = 0; i < N_SITES; i++) {
        double pred = tps::eval_tps_point(exact_tps, sites[i].x, sites[i].y);
        if (fabs(pred - sites[i].z) > 1e-5) return 0xDEAD0005ULL;
    }

    /* Regularized smoothing TPS (lambda = 1e-4) */
    tps::TpsModel smooth_tps = tps::fit_tps(sites, N_SITES, 1e-4);
    if (smooth_tps.solve_residual_inf > 1e-6) return 0xDEAD0006ULL;

    /* Evaluate both models onto 80x80 DEM elevation grids */
    constexpr int32_t GX = 80;
    constexpr int32_t GY = 80;
    double *dem_exact = static_cast<double *>(glorp_malloc(GX * GY * sizeof(double)));
    double *dem_smooth = static_cast<double *>(glorp_malloc(GX * GY * sizeof(double)));

    tps::eval_tps_grid(exact_tps, GX, GY, 0.0, 1.0, 0.0, 1.0, dem_exact);
    tps::eval_tps_grid(smooth_tps, GX, GY, 0.0, 1.0, 0.0, 1.0, dem_smooth);

    /* Compute elevation RMSE vs true terrain and terrain roughness metrics */
    double mse_exact = 0.0;
    double mse_smooth = 0.0;
    double diff_rms = 0.0;
    uint64_t digest = 0x9e3779b97f4a7c15ULL;

    for (int32_t iy = 0; iy < GY; iy++) {
        double py = static_cast<double>(iy) / static_cast<double>(GY - 1);
        for (int32_t ix = 0; ix < GX; ix++) {
            double px = static_cast<double>(ix) / static_cast<double>(GX - 1);
            size_t idx = static_cast<size_t>(iy) * GX + ix;
            double truth = geophysical_terrain(px, py);
            double de = dem_exact[idx] - truth;
            double ds = dem_smooth[idx] - truth;
            double dd = dem_exact[idx] - dem_smooth[idx];
            mse_exact += de * de;
            mse_smooth += ds * ds;
            diff_rms += dd * dd;

            if (((ix + iy) & 3) == 0) {
                uint64_t pair[2] = {
                    quantize_double(dem_exact[idx], 1e5),
                    quantize_double(dem_smooth[idx], 1e5)
                };
                digest = XXH64(pair, sizeof(pair), digest);
            }
        }
    }

    uint64_t summary[5] = {
        quantize_double(exact_tps.bending_energy, 1e3),
        quantize_double(smooth_tps.bending_energy, 1e3),
        quantize_double(mse_exact, 1e3),
        quantize_double(mse_smooth, 1e3),
        quantize_double(diff_rms, 1e4)
    };
    digest = XXH64(summary, sizeof(summary), digest);
    return digest;
}
