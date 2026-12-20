module boids;

import vec_math;
import spatial_grid;

extern(C) @nogc nothrow:

struct FlockParams {
    uint count;
    float world_size;
    float perception_radius;
    float separation_radius;
    float min_speed;
    float max_speed;
    float max_force;
    float w_separation;
    float w_alignment;
    float w_cohesion;
    float fov_cos;
    float dt;
}

struct FlockWorld {
    Vec3[MAX_BOIDS] pos;
    Vec3[MAX_BOIDS] vel;
    Vec3[MAX_BOIDS] acc;
    SpatialGrid grid;
    ulong total_neighbor_checks;
    ulong total_neighbors_matched;
}

private uint lcg_next(uint* state) {
    *state = (*state) * 1664525u + 1013904223u;
    return *state;
}

private float rand_unit(uint* state) {
    uint r = lcg_next(state);
    return cast(float)(r >> 8) * (1.0f / 16777216.0f);
}

void flock_seed(FlockWorld* w, const(FlockParams)* p, uint seed) {
    uint rng = seed;
    w.total_neighbor_checks = 0;
    w.total_neighbors_matched = 0;
    grid_init(&w.grid, p.perception_radius);

    float half_w = 0.5f * p.world_size;
    for (uint i = 0; i < p.count; i++) {
        // Initialize two dense counter-rotating murmuration clusters inside the volume
        float cluster_off = (i & 1u) ? -14.0f : 14.0f;
        float px = half_w + cluster_off + (rand_unit(&rng) - 0.5f) * 44.0f;
        float py = half_w + (rand_unit(&rng) - 0.5f) * 40.0f;
        float pz = half_w + (rand_unit(&rng) - 0.5f) * 44.0f;

        float vx = (rand_unit(&rng) - 0.5f) * 2.0f;
        float vy = (rand_unit(&rng) - 0.5f) * 1.2f;
        float vz = (rand_unit(&rng) - 0.5f) * 2.0f;
        float spd = p.min_speed + rand_unit(&rng) * (p.max_speed - p.min_speed);
        Vec3 v = v3_set_mag(Vec3(vx, vy, vz), spd);
        if (v3_len_sq(v) < 1e-6f) {
            v = Vec3(p.min_speed, 0.0f, 0.0f);
        }

        w.pos[i] = Vec3(px, py, pz);
        w.vel[i] = v;
        w.acc[i] = Vec3(0.0f, 0.0f, 0.0f);
    }
}

void flock_step(FlockWorld* w, const(FlockParams)* p, uint step_idx) {
    grid_rebuild(&w.grid, w.pos.ptr, p.count);

    float r_perc_sq = p.perception_radius * p.perception_radius;
    float r_sep_sq = p.separation_radius * p.separation_radius;
    float margin = 10.0f;
    float upper = p.world_size - margin;

    // Moving roost/attractor and predator wave source for dynamic murmuration waves
    float phase = cast(float)step_idx * 0.11f;
    float half_w = 0.5f * p.world_size;
    Vec3 roost = Vec3(
        half_w + 22.0f * approx_cos(phase),
        half_w + 10.0f * approx_sin(phase * 1.7f),
        half_w + 22.0f * approx_sin(phase)
    );

    ulong checks = 0;
    ulong matched = 0;

    for (uint i = 0; i < p.count; i++) {
        Vec3 pi = w.pos[i];
        Vec3 vi = w.vel[i];
        float vi_len_sq = v3_len_sq(vi);
        float inv_vi_len = vi_len_sq > 1e-10f ? (1.0f / fast_sqrtf(vi_len_sq)) : 0.0f;
        Vec3 fwd = v3_scale(vi, inv_vi_len);

        int cx = w.grid.cell_x[i];
        int cy = w.grid.cell_y[i];
        int cz = w.grid.cell_z[i];

        Vec3 sep_sum = Vec3(0.0f, 0.0f, 0.0f);
        Vec3 ali_sum = Vec3(0.0f, 0.0f, 0.0f);
        Vec3 coh_sum = Vec3(0.0f, 0.0f, 0.0f);
        uint sep_cnt = 0;
        uint perc_cnt = 0;

        for (int dz = -1; dz <= 1; dz++) {
            for (int dy = -1; dy <= 1; dy++) {
                for (int dx = -1; dx <= 1; dx++) {
                    int ncx = cx + dx;
                    int ncy = cy + dy;
                    int ncz = cz + dz;
                    uint bucket = hash_cell(ncx, ncy, ncz);
                    int j = w.grid.head[bucket];
                    while (j >= 0) {
                        uint ju = cast(uint)j;
                        checks++;
                        if (ju != i &&
                            w.grid.cell_x[ju] == ncx &&
                            w.grid.cell_y[ju] == ncy &&
                            w.grid.cell_z[ju] == ncz) {
                            Vec3 diff = v3_sub(w.pos[ju], pi);
                            float dsq = v3_len_sq(diff);
                            if (dsq > 1e-10f && dsq < r_perc_sq) {
                                // Field-of-view check (exclude blind spot directly behind boid)
                                float inv_d = 1.0f / fast_sqrtf(dsq);
                                float cos_ang = v3_dot(fwd, v3_scale(diff, inv_d));
                                if (cos_ang >= p.fov_cos) {
                                    matched++;
                                    perc_cnt++;
                                    ali_sum = v3_add(ali_sum, w.vel[ju]);
                                    coh_sum = v3_add(coh_sum, w.pos[ju]);
                                    if (dsq < r_sep_sq) {
                                        float inv_dsq = 1.0f / dsq;
                                        sep_sum.x -= diff.x * inv_dsq;
                                        sep_sum.y -= diff.y * inv_dsq;
                                        sep_sum.z -= diff.z * inv_dsq;
                                        sep_cnt++;
                                    }
                                }
                            }
                        }
                        j = w.grid.next[ju];
                    }
                }
            }
        }

        Vec3 force = Vec3(0.0f, 0.0f, 0.0f);

        if (sep_cnt > 0) {
            Vec3 desired = v3_set_mag(sep_sum, p.max_speed);
            Vec3 steer = v3_limit(v3_sub(desired, vi), p.max_force);
            force = v3_add(force, v3_scale(steer, p.w_separation));
        }
        if (perc_cnt > 0) {
            float inv_n = 1.0f / cast(float)perc_cnt;
            Vec3 avg_vel = v3_set_mag(v3_scale(ali_sum, inv_n), p.max_speed);
            Vec3 steer_ali = v3_limit(v3_sub(avg_vel, vi), p.max_force);
            force = v3_add(force, v3_scale(steer_ali, p.w_alignment));

            Vec3 center = v3_scale(coh_sum, inv_n);
            Vec3 desired_coh = v3_set_mag(v3_sub(center, pi), p.max_speed);
            Vec3 steer_coh = v3_limit(v3_sub(desired_coh, vi), p.max_force);
            force = v3_add(force, v3_scale(steer_coh, p.w_cohesion));
        }

        // Gentle roost attraction keeps murmuration cohesive in open airspace
        Vec3 to_roost = v3_sub(roost, pi);
        float roost_dist_sq = v3_len_sq(to_roost);
        if (roost_dist_sq > 16.0f) {
            Vec3 roost_dir = v3_set_mag(to_roost, 1.4f);
            force = v3_add(force, roost_dir);
        }

        // Soft containment wall steering
        enum float wall_turn = 16.0f;
        if (pi.x < margin) force.x += wall_turn * (margin - pi.x) / margin;
        else if (pi.x > upper) force.x -= wall_turn * (pi.x - upper) / margin;
        if (pi.y < margin) force.y += wall_turn * (margin - pi.y) / margin;
        else if (pi.y > upper) force.y -= wall_turn * (pi.y - upper) / margin;
        if (pi.z < margin) force.z += wall_turn * (margin - pi.z) / margin;
        else if (pi.z > upper) force.z -= wall_turn * (pi.z - upper) / margin;

        w.acc[i] = force;
    }

    w.total_neighbor_checks += checks;
    w.total_neighbors_matched += matched;

    float dt = p.dt;
    for (uint i = 0; i < p.count; i++) {
        Vec3 v = v3_add(w.vel[i], v3_scale(w.acc[i], dt));
        float spd_sq = v3_len_sq(v);
        if (spd_sq < p.min_speed * p.min_speed) {
            v = v3_set_mag(v, p.min_speed);
        } else if (spd_sq > p.max_speed * p.max_speed) {
            v = v3_set_mag(v, p.max_speed);
        }
        w.vel[i] = v;
        w.pos[i] = v3_add(w.pos[i], v3_scale(v, dt));
    }
}
