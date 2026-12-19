module main;

import types;
import math_simd;
import mac_grid;
import pressure;
import particles;
import scenes;

types::FlipGrid g_grid;
types::ParticleSystem g_ps;

fn void step_flip(types::FlipGrid* g, types::ParticleSystem* ps, float dt,
                  float wave_force, types::SimStats* stats) {
    // 1. Classify cells & P2G staggered MAC velocity transfer
    mac_grid::prepare_and_classify(g, ps);
    mac_grid::particles_to_grid(g, ps);
    mac_grid::enforce_solid_boundaries(g);

    // 2. Save pre-force/pre-projection MAC velocities via bulk-memory copy for FLIP deltas
    mac_grid::save_prev_velocities(g);

    // 3. External gravity + optional wave-maker forcing
    mac_grid::apply_forces(g, dt, wave_force);
    mac_grid::enforce_solid_boundaries(g);

    // 4. Incompressible Poisson pressure projection via Jacobi-PCG (SIMD128)
    float div_before = 0.0;
    float div_after = 0.0;
    uint iters = pressure::solve_pressure_pcg(g, dt, 44, &div_before, &div_after);
    stats.div_before_sum += div_before;
    stats.div_after_sum += div_after;
    stats.pcg_iters += iters;

    // 5. Extrapolate fluid face velocities into adjacent air cells & compute FLIP velocity deltas
    mac_grid::extrapolate_velocities(g, 3);
    mac_grid::enforce_solid_boundaries(g);
    mac_grid::compute_velocity_deltas(g);

    // 6. G2P 95% FLIP / 5% PIC velocity blend
    particles::grid_to_particles_flip_pic(g, ps);

    // 7. RK2 midpoint advection + spatial-hash particle separation
    particles::advect_particles_rk2(g, ps, dt);
    particles::separate_particles(g, ps, 2);
}

fn ulong collect_and_hash_scene(types::FlipGrid* g, types::ParticleSystem* ps,
                                types::SimStats* stats, ulong h) {
    float ke = 0.0;
    float max_spd = 0.0;
    float peak_y = 0.0;
    uint splashes = 0;
    float splash_thresh = 24.0 * types::CELL_SIZE;

    for (uint p = 0; p < ps.count; p++) {
        float x = ps.px[p];
        float y = ps.py[p];
        float vx = ps.vx[p];
        float vy = ps.vy[p];

        float spd2 = vx * vx + vy * vy;
        ke += 0.5 * spd2;
        if (spd2 > max_spd) max_spd = spd2;
        if (y > peak_y) peak_y = y;
        if (y > splash_thresh) splashes++;

        if ((p & 3) == 0) {
            h = math_simd::fnv1a64_f32(h, x);
            h = math_simd::fnv1a64_f32(h, y);
            h = math_simd::fnv1a64_f32(h, vx);
            h = math_simd::fnv1a64_f32(h, vy);
        }
    }

    // Hash MAC velocity-delta and pressure fields
    for (uint i = 0; i < types::U_COUNT; i += 8) {
        h = math_simd::fnv1a64_f32(h, g.u_delta[i]);
    }
    for (uint i = 0; i < types::V_COUNT; i += 8) {
        h = math_simd::fnv1a64_f32(h, g.v_delta[i]);
    }
    for (uint i = 0; i < types::CELLS; i += 8) {
        h = math_simd::fnv1a64_f32(h, g.p[i]);
    }

    stats.total_ke = ke;
    stats.max_speed = math_simd::sqrt_f32(max_spd);
    stats.peak_height = peak_y;
    stats.splash_count = splashes;

    h = math_simd::fnv1a64_f32(h, stats.total_ke);
    h = math_simd::fnv1a64_f32(h, stats.max_speed);
    h = math_simd::fnv1a64_f32(h, stats.peak_height);
    h = math_simd::fnv1a64_u64(h, (ulong)stats.splash_count);
    h = math_simd::fnv1a64_u64(h, (ulong)stats.pcg_iters);
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;
    float dt = 0.016;

    // ------------------------------------------------------------------------
    // Scenario 1: Energetic Plunging Ocean Breaker over Sloped Submerged Reef
    // ------------------------------------------------------------------------
    types::SimStats stats1 = {};
    scenes::init_ocean_breaker(&g_grid, &g_ps);

    for (uint step = 0; step < 36; step++) {
        // Pulsed left-wall wave-maker surge during first 16 steps
        float wave_f = step < 16 ? 7.5 : 0.0;
        step_flip(&g_grid, &g_ps, dt, wave_f, &stats1);
    }

    // Physical sanity checks: PCG must reduce divergence and wave must remain energetic
    if (stats1.div_after_sum >= stats1.div_before_sum) return 0xDEAD0001;
    h = collect_and_hash_scene(&g_grid, &g_ps, &stats1, h);
    if (stats1.total_ke < 50.0 || stats1.max_speed < 0.5) return 0xDEAD0002;

    // ------------------------------------------------------------------------
    // Scenario 2: Twin Colliding Dam-Break + Overhead Continuous Pouring Jet
    // ------------------------------------------------------------------------
    types::SimStats stats2 = {};
    scenes::init_pouring_dam_break(&g_grid, &g_ps);
    uint pour_rng = 0xF11D2026;

    for (uint step = 0; step < 32; step++) {
        if (step < 24) {
            scenes::inject_pouring_jet(&g_ps, step, &pour_rng);
        }
        step_flip(&g_grid, &g_ps, dt, 0.0, &stats2);
    }

    if (stats2.div_after_sum >= stats2.div_before_sum) return 0xDEAD0003;
    h = collect_and_hash_scene(&g_grid, &g_ps, &stats2, h);
    if (stats2.total_ke < 50.0 || stats2.pcg_iters < 32) return 0xDEAD0004;

    return h;
}
