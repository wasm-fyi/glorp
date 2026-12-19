#include "rod.hpp"
#include "xxhash.h"

static inline uint64_t quant_f64(double v, double scale) {
    if (!isfinite(v)) return 0ULL;
    double s = v * scale;
    if (s > 1e15) s = 1e15;
    if (s < -1e15) s = -1e15;
    return (uint64_t)(int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

static uint64_t run_plectoneme_coiling(void) {
    RodParams params{
        120.0, // ks
        1.8,   // kb1
        1.8,   // kb2
        1.4,   // kt
        0.045, // radius
        280.0, // k_contact
        0.05,  // mass_per_len
        0.06,  // damping
        false
    };
    const int n_v = 40;
    RodState *rod = rod_create(n_v, false, params);
    double L = 2.0;
    double dl = L / (double)(n_v - 1);
    for (int i = 0; i < n_v; i++) {
        double s = (double)i * dl;
        // Tiny out-of-plane imperfection seeds bifurcation into helical plectoneme
        rod->pos[i] = v3(s, 0.004 * sin(M_PI * s / L), 0.003 * sin(2.0 * M_PI * s / L));
    }
    for (int i = 0; i < rod->n_edges; i++) rod->rest_len[i] = dl;
    for (int i = 0; i < n_v; i++) {
        rod->voronoi_len[i] = (i == 0 || i == n_v - 1) ? 0.5 * dl : dl;
    }
    rod_init_bishop_frames(rod);

    rod->pinned[0] = true;
    rod->pin_pos[0] = rod->pos[0];
    rod->pinned[1] = true;
    rod->pin_pos[1] = rod->pos[1];
    rod->pinned[n_v - 2] = true;
    rod->pin_pos[n_v - 2] = rod->pos[n_v - 2];
    rod->pinned[n_v - 1] = true;
    rod->pin_pos[n_v - 1] = v3(L - 0.18, 0.0, 0.0); // Slight slackening allows loop formation

    rod->pin_theta[0] = true;
    rod->pin_theta_v[0] = 0.0;
    rod->pin_theta[rod->n_edges - 1] = true;

    int total_iters = 0;
    for (int step = 0; step < 28; step++) {
        double target_twist = 3.2 * M_PI * ((double)(step + 1) / 28.0);
        rod->pin_theta_v[rod->n_edges - 1] = target_twist;
        // Gradually bring right clamp inward so plectoneme writhes
        double x_right = L - 0.22 * ((double)(step + 1) / 28.0);
        rod->pin_pos[n_v - 1] = v3(x_right, 0.0, 0.0);
        rod->pin_pos[n_v - 2] = v3(x_right - dl, 0.0, 0.0);

        total_iters += rod_newton_step(rod, 0.02, 12, 1e-6);

        double tw = 0.0, wr = 0.0;
        rod_compute_twist_and_writhe(rod, &tw, &wr);
        double e = rod_compute_energy_and_grad(rod, 0.02, false, rod->grad);
        rod_bank_commit_snapshot(step, n_v, e, tw, wr);
    }

    for (int e = 0; e < rod->n_edges; e++) {
        rod_bank_store_frame(e, &rod->ref_u[e].x, &rod->tangent[e].x, rod->theta[e], v_norm(rod->kb[e]));
    }

    uint64_t buf[64];
    int idx = 0;
    buf[idx++] = (uint64_t)total_iters;
    double tw = 0.0, wr = 0.0;
    double lk = rod_compute_twist_and_writhe(rod, &tw, &wr);
    buf[idx++] = quant_f64(tw, 1e6);
    buf[idx++] = quant_f64(wr, 1e6);
    buf[idx++] = quant_f64(lk, 1e6);
    double e_final = rod_compute_energy_and_grad(rod, 0.02, false, rod->grad);
    buf[idx++] = quant_f64(e_final, 1e4);
    for (int i = 0; i < n_v && idx + 3 <= 64; i += 2) {
        buf[idx++] = quant_f64(rod->pos[i].x, 1e5);
        buf[idx++] = quant_f64(rod->pos[i].y, 1e5);
        buf[idx++] = quant_f64(rod->pos[i].z, 1e5);
    }
    return XXH64(buf, (size_t)idx * sizeof(uint64_t), 0xB1540F01ULL);
}

static uint64_t run_snap_through_buckling(void) {
    RodParams params{
        180.0, // ks
        2.4,   // kb1
        0.9,   // kb2 (anisotropic strip cross-section)
        1.1,   // kt
        0.02,  // radius
        0.0,   // no self-contact needed
        0.04,
        0.08,
        false
    };
    const int n_v = 32;
    RodState *rod = rod_create(n_v, false, params);
    double L = 1.6;
    double dl = L / (double)(n_v - 1);
    for (int i = 0; i < n_v; i++) {
        double s = (double)i * dl;
        // Pre-buckled upward arch
        rod->pos[i] = v3(s * 0.94, 0.14 * sin(M_PI * s / L), 0.002 * sin(2.0 * M_PI * s / L));
    }
    for (int i = 0; i < rod->n_edges; i++) {
        rod->rest_len[i] = dl;
        rod->theta[i] = 0.05 * sin(0.2 * i);
    }
    for (int i = 0; i < n_v; i++) {
        rod->voronoi_len[i] = (i == 0 || i == n_v - 1) ? 0.5 * dl : dl;
    }
    rod_init_bishop_frames(rod);

    rod->pinned[0] = true;
    rod->pin_pos[0] = rod->pos[0];
    rod->pinned[n_v - 1] = true;
    rod->pin_pos[n_v - 1] = rod->pos[n_v - 1];
    rod->pin_theta[0] = true;
    rod->pin_theta_v[0] = 0.0;
    rod->pin_theta[rod->n_edges - 1] = true;
    rod->pin_theta_v[rod->n_edges - 1] = 0.6;

    // Apply lateral downward snap-through impulse via initial velocity on middle nodes
    for (int i = n_v / 4; i < (3 * n_v) / 4; i++) {
        rod->vel[i] = v3(0.0, -1.8, 0.15);
    }

    int total_iters = 0;
    for (int step = 0; step < 24; step++) {
        total_iters += rod_newton_step(rod, 0.015, 10, 1e-6);
    }

    double e_final = rod_compute_energy_and_grad(rod, 0.015, false, rod->grad);
    uint64_t buf[64];
    int idx = 0;
    buf[idx++] = (uint64_t)total_iters;
    buf[idx++] = quant_f64(e_final, 1e4);
    for (int i = 0; i < n_v && idx + 3 <= 64; i += 2) {
        buf[idx++] = quant_f64(rod->pos[i].x, 1e5);
        buf[idx++] = quant_f64(rod->pos[i].y, 1e5);
        buf[idx++] = quant_f64(rod->pos[i].z, 1e5);
    }
    return XXH64(buf, (size_t)idx * sizeof(uint64_t), 0x54A9B0C4ULL);
}

static uint64_t run_twisted_closed_ring(void) {
    RodParams params{
        140.0,
        1.5,
        1.5,
        1.8,
        0.04,
        200.0,
        0.05,
        0.07,
        true
    };
    const int n_v = 36;
    RodState *rod = rod_create(n_v, true, params);
    double R = 0.45;
    for (int i = 0; i < n_v; i++) {
        double phi = 2.0 * M_PI * (double)i / (double)n_v;
        rod->pos[i] = v3(R * cos(phi), R * sin(phi), 0.015 * sin(2.0 * phi));
    }
    double chord = v_norm(v_sub(rod->pos[1], rod->pos[0]));
    for (int i = 0; i < rod->n_edges; i++) {
        rod->rest_len[i] = chord;
        // Impose 2*pi * 2 total twist along the closed ring -> Michell's writhe instability!
        rod->theta[i] = 4.0 * M_PI * (double)i / (double)n_v;
    }
    for (int i = 0; i < n_v; i++) rod->voronoi_len[i] = chord;
    rod_init_bishop_frames(rod);

    rod->pinned[0] = true;
    rod->pin_pos[0] = rod->pos[0];
    rod->pin_theta[0] = true;
    rod->pin_theta_v[0] = 0.0;

    int total_iters = 0;
    for (int step = 0; step < 22; step++) {
        total_iters += rod_newton_step(rod, 0.02, 10, 1e-6);
    }

    double tw = 0.0, wr = 0.0;
    double lk = rod_compute_twist_and_writhe(rod, &tw, &wr);
    double e_final = rod_compute_energy_and_grad(rod, 0.02, false, rod->grad);
    rod_bank_commit_snapshot(99, n_v, e_final, tw, wr);

    uint64_t buf[32];
    int idx = 0;
    buf[idx++] = (uint64_t)total_iters;
    buf[idx++] = quant_f64(tw, 1e6);
    buf[idx++] = quant_f64(wr, 1e6);
    buf[idx++] = quant_f64(lk, 1e6);
    buf[idx++] = quant_f64(e_final, 1e4);
    for (int i = 0; i < n_v && idx + 2 <= 32; i += 3) {
        buf[idx++] = quant_f64(rod->pos[i].y, 1e5);
        buf[idx++] = quant_f64(rod->pos[i].z, 1e5);
    }
    return XXH64(buf, (size_t)idx * sizeof(uint64_t), 0xC105ED77ULL);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    rod_bank_reset();

    uint64_t h1 = run_plectoneme_coiling();
    uint64_t h2 = run_snap_through_buckling();
    uint64_t h3 = run_twisted_closed_ring();
    uint64_t h_bank = rod_bank_digest();

    uint64_t out[4] = {h1, h2, h3, h_bank};
    return XXH64(out, sizeof(out), 0xE1A571C0ULL);
}
