module main;

import vec_math;
import spatial_grid;
import boids;

extern(C) @nogc nothrow:

private __gshared FlockWorld g_world;

private ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private uint quantize_f32(float x, float scale) {
    int q = cast(int)(x * scale);
    return cast(uint)q;
}

private bool verify_flocking_invariants() {
    FlockParams p;
    p.count = 2;
    p.world_size = 128.0f;
    p.perception_radius = 4.0f;
    p.separation_radius = 2.0f;
    p.min_speed = 2.5f;
    p.max_speed = 9.0f;
    p.max_force = 14.0f;
    p.w_separation = 1.85f;
    p.w_alignment = 1.05f;
    p.w_cohesion = 0.85f;
    p.fov_cos = -0.5f;
    p.dt = 0.04f;

    grid_init(&g_world.grid, p.perception_radius);
    g_world.total_neighbor_checks = 0;
    g_world.total_neighbors_matched = 0;
    // Two boids very close side-by-side moving along +Z must separate along X
    g_world.pos[0] = Vec3(63.6f, 64.0f, 64.0f);
    g_world.pos[1] = Vec3(64.4f, 64.0f, 64.0f);
    g_world.vel[0] = Vec3(0.0f, 0.0f, 5.0f);
    g_world.vel[1] = Vec3(0.0f, 0.0f, 5.0f);

    flock_step(&g_world, &p, 0);
    if (!(g_world.vel[0].x < -0.01f && g_world.vel[1].x > 0.01f)) {
        return false;
    }
    return true;
}

ulong benchmark() {
    if (!verify_flocking_invariants()) {
        return 0xDEAD000200000001UL;
    }

    FlockParams params;
    params.count = MAX_BOIDS;
    params.world_size = 128.0f;
    params.perception_radius = 4.0f;
    params.separation_radius = 1.6f;
    params.min_speed = 2.5f;
    params.max_speed = 9.0f;
    params.max_force = 14.0f;
    params.w_separation = 1.85f;
    params.w_alignment = 1.05f;
    params.w_cohesion = 0.85f;
    params.fov_cos = -0.35f;
    params.dt = 0.04f;

    flock_seed(&g_world, &params, 0x517CC1B7u);

    enum uint NUM_STEPS = 40;
    for (uint s = 0; s < NUM_STEPS; s++) {
        flock_step(&g_world, &params, s);
    }

    // Compute flock polarization order parameter and checksum over all agents
    Vec3 sum_dir = Vec3(0.0f, 0.0f, 0.0f);
    ulong h = 14695981039346656037UL;
    h = fnv1a64(h, g_world.total_neighbor_checks);
    h = fnv1a64(h, g_world.total_neighbors_matched);

    for (uint i = 0; i < params.count; i++) {
        Vec3 v = g_world.vel[i];
        float spd = fast_sqrtf(v3_len_sq(v));
        if (spd < params.min_speed - 1e-3f || spd > params.max_speed + 1e-3f) {
            return 0xDEAD000200000002UL;
        }
        sum_dir = v3_add(sum_dir, v3_scale(v, 1.0f / spd));
        h = fnv1a64(h, quantize_f32(g_world.pos[i].x, 1024.0f));
        h = fnv1a64(h, quantize_f32(g_world.pos[i].y, 1024.0f));
        h = fnv1a64(h, quantize_f32(g_world.pos[i].z, 1024.0f));
        h = fnv1a64(h, quantize_f32(v.x, 1024.0f));
        h = fnv1a64(h, quantize_f32(v.y, 1024.0f));
        h = fnv1a64(h, quantize_f32(v.z, 1024.0f));
    }

    float polarization = fast_sqrtf(v3_len_sq(sum_dir)) / cast(float)params.count;
    h = fnv1a64(h, quantize_f32(polarization, 65536.0f));
    return h;
}
