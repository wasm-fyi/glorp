#include "crowd.hpp"
#include "glorp_shim.h"
#include "math.h"
#include "xxhash.h"
#include <wasm_simd128.h>

/* Helbing social-force parameters */
static constexpr float TAU_RELAX   = 0.50f;
static constexpr float A_SOC       = 2000.0f;
static constexpr float B_SOC       = 0.08f;
static constexpr float K_BODY      = 1.2e5f;
static constexpr float KAPPA_FRIC  = 2.4e5f;
static constexpr float WALL_A      = 2200.0f;
static constexpr float WALL_B      = 0.08f;
static constexpr float DT_STEP     = 0.025f;

static inline float clampf(float v, float lo, float hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static void compute_forces(
    const AgentVec4 *pos,
    const AgentVec4 *vel,
    const AgentMeta *meta,
    const SpatialGrid &grid,
    const WallSeg *walls,
    int32_t num_walls,
    int32_t num_agents,
    AgentVec4 *acc,
    uint32_t &jam_events
) {
    for (int32_t i = 0; i < num_agents; i++) {
        if (meta[i].evacuated) {
            acc[i] = { 0.0f, 0.0f, 0.0f, 0.0f };
            continue;
        }

        const float px = pos[i].x;
        const float py = pos[i].y;
        const float vx = vel[i].x;
        const float vy = vel[i].y;

        /* 1. Driving force toward desired goal */
        float gx = meta[i].goal_x - px;
        float gy = meta[i].goal_y - py;
        float gdist = (float)sqrt((double)(gx * gx + gy * gy)) + 1e-6f;
        float ex = gx / gdist;
        float ey = gy / gdist;

        float fx = meta[i].mass * (meta[i].desired_speed * ex - vx) / TAU_RELAX;
        float fy = meta[i].mass * (meta[i].desired_speed * ey - vy) / TAU_RELAX;

        /* 2. Spatial grid neighbor pedestrian repulsion (elliptical anisotropic + physical contact) */
        int32_t cx = (int32_t)((px - grid.origin_x) / grid.cell_size);
        int32_t cy = (int32_t)((py - grid.origin_y) / grid.cell_size);
        if (cx < 0) cx = 0;
        if (cx >= grid.cols) cx = grid.cols - 1;
        if (cy < 0) cy = 0;
        if (cy >= grid.rows) cy = grid.rows - 1;

        for (int32_t dy_c = -1; dy_c <= 1; dy_c++) {
            int32_t ny = cy + dy_c;
            if (ny < 0 || ny >= grid.rows) continue;
            for (int32_t dx_c = -1; dx_c <= 1; dx_c++) {
                int32_t nx = cx + dx_c;
                if (nx < 0 || nx >= grid.cols) continue;

                int32_t j = grid.cell_head[ny * grid.cols + nx];
                while (j >= 0) {
                    if (j != i && !meta[j].evacuated) {
                        float rx = px - pos[j].x;
                        float ry = py - pos[j].y;
                        float d2 = rx * rx + ry * ry;
                        if (d2 < 9.0f && d2 > 1e-8f) {
                            float d = (float)sqrt((double)d2);
                            float nx_ij = rx / d;
                            float ny_ij = ry / d;
                            float rij = meta[i].radius + meta[j].radius;

                            /* Elliptical specification: relative displacement along j's heading step */
                            float vjx = vel[j].x;
                            float vjy = vel[j].y;
                            float vj_mag = (float)sqrt((double)(vjx * vjx + vjy * vjy));
                            float step_x = vjx * 0.35f;
                            float step_y = vjy * 0.35f;
                            float rx2 = rx - step_x;
                            float ry2 = ry - step_y;
                            float d_step = (float)sqrt((double)(rx2 * rx2 + ry2 * ry2));
                            float b_semi = 0.5f * (float)sqrt((double)clampf((d + d_step) * (d + d_step) - (vj_mag * 0.35f) * (vj_mag * 0.35f), 0.01f, 100.0f));

                            float exp_arg = clampf((rij - b_semi) / B_SOC, -16.0f, 4.0f);
                            float f_soc = A_SOC * (float)exp((double)exp_arg);

                            /* Anisotropic field-of-view weight */
                            float cos_phi = -(nx_ij * ex + ny_ij * ey);
                            float fov = 0.55f + 0.45f * (0.5f * (1.0f + cos_phi));
                            float f_mag = f_soc * fov;

                            /* Physical body compression + sliding friction when overlapping */
                            float overlap = rij - d;
                            float f_tan = 0.0f;
                            if (overlap > 0.0f) {
                                f_mag += K_BODY * overlap;
                                float tx = -ny_ij;
                                float ty = nx_ij;
                                float dv_t = (vel[j].x - vx) * tx + (vel[j].y - vy) * ty;
                                f_tan = KAPPA_FRIC * overlap * dv_t;
                            }

                            /* Relaxed-SIMD accumulation for normal + tangential forces */
                            v128_t vn = wasm_f32x4_make(nx_ij, ny_ij, 0.0f, 0.0f);
                            v128_t vt = wasm_f32x4_make(-ny_ij, nx_ij, 0.0f, 0.0f);
                            v128_t vf = wasm_f32x4_relaxed_madd(vn, wasm_f32x4_splat(f_mag),
                                        wasm_f32x4_mul(vt, wasm_f32x4_splat(f_tan)));
                            fx += wasm_f32x4_extract_lane(vf, 0);
                            fy += wasm_f32x4_extract_lane(vf, 1);
                        }
                    }
                    j = grid.agent_next[j];
                }
            }
        }

        /* 3. Wall segment repulsion + physical contact */
        for (int32_t w = 0; w < num_walls; w++) {
            float wx = walls[w].x1 - walls[w].x0;
            float wy = walls[w].y1 - walls[w].y0;
            float wlen2 = wx * wx + wy * wy + 1e-8f;
            float t = clampf(((px - walls[w].x0) * wx + (py - walls[w].y0) * wy) / wlen2, 0.0f, 1.0f);
            float cx_w = walls[w].x0 + t * wx;
            float cy_w = walls[w].y0 + t * wy;
            float rx = px - cx_w;
            float ry = py - cy_w;
            float d = (float)sqrt((double)(rx * rx + ry * ry)) + 1e-6f;
            if (d < 2.2f) {
                float nwx = rx / d;
                float nwy = ry / d;
                float exp_arg = clampf((meta[i].radius - d) / WALL_B, -16.0f, 4.0f);
                float f_wall = WALL_A * (float)exp((double)exp_arg);
                float overlap = meta[i].radius - d;
                float f_wtan = 0.0f;
                if (overlap > 0.0f) {
                    f_wall += K_BODY * overlap;
                    float tx = -nwy;
                    float ty = nwx;
                    float vt = vx * tx + vy * ty;
                    f_wtan = -KAPPA_FRIC * overlap * vt;
                }
                fx += f_wall * nwx + f_wtan * (-nwy);
                fy += f_wall * nwy + f_wtan * nwx;
            }
        }

        float fpair[2] = { fx, fy };
        jam_events += (uint32_t)crowd_clamp_force_exn(fpair, 9500.0f);
        float inv_m = 1.0f / meta[i].mass;
        acc[i] = { fpair[0] * inv_m, fpair[1] * inv_m, 0.0f, 0.0f };
    }
}

static CrowdResult simulate_crowd(
    AgentVec4 *pos,
    AgentVec4 *vel,
    AgentMeta *meta,
    const WallSeg *walls,
    int32_t num_walls,
    int32_t num_agents,
    int32_t steps,
    bool periodic_x,
    float corr_len,
    float evac_x,
    SpatialGrid &grid
) {
    AgentVec4 *acc = (AgentVec4 *)glorp_malloc((size_t)num_agents * sizeof(AgentVec4));
    AgentVec4 *acc_next = (AgentVec4 *)glorp_malloc((size_t)num_agents * sizeof(AgentVec4));
    for (int32_t i = 0; i < num_agents; i++) {
        acc[i] = { 0.0f, 0.0f, 0.0f, 0.0f };
        acc_next[i] = { 0.0f, 0.0f, 0.0f, 0.0f };
    }

    uint32_t jam_events = 0;
    uint32_t evacuated = 0;

    grid.rebuild(pos, meta, num_agents);
    compute_forces(pos, vel, meta, grid, walls, num_walls, num_agents, acc, jam_events);

    for (int32_t s = 0; s < steps; s++) {
        /* Tail-recursive Wasm 3.0 Verlet position update */
        crowd_verlet_pos_batch(pos, vel, acc, num_agents, DT_STEP);

        if (periodic_x) {
            for (int32_t i = 0; i < num_agents; i++) {
                if (pos[i].x < 0.0f) pos[i].x += corr_len;
                if (pos[i].x >= corr_len) pos[i].x -= corr_len;
                meta[i].goal_x = pos[i].x + (float)meta[i].group_dir * 8.0f;
            }
        } else {
            for (int32_t i = 0; i < num_agents; i++) {
                if (!meta[i].evacuated && pos[i].x >= evac_x) {
                    meta[i].evacuated = 1;
                    evacuated++;
                }
            }
        }

        grid.rebuild(pos, meta, num_agents);
        compute_forces(pos, vel, meta, grid, walls, num_walls, num_agents, acc_next, jam_events);

        /* Complete Velocity-Verlet velocity update */
        v128_t half_dt = wasm_f32x4_splat(0.5f * DT_STEP);
        for (int32_t i = 0; i < num_agents; i++) {
            if (meta[i].evacuated) {
                vel[i] = { 0.0f, 0.0f, 0.0f, 0.0f };
                acc[i] = { 0.0f, 0.0f, 0.0f, 0.0f };
                continue;
            }
            v128_t vv = wasm_v128_load(&vel[i]);
            v128_t va0 = wasm_v128_load(&acc[i]);
            v128_t va1 = wasm_v128_load(&acc_next[i]);
            v128_t vn = wasm_f32x4_relaxed_madd(wasm_f32x4_add(va0, va1), half_dt, vv);
            wasm_v128_store(&vel[i], vn);
            acc[i] = acc_next[i];
        }
    }

    /* Compute lane order parameter & mean speed */
    float lane_score = 0.0f;
    float speed_sum = 0.0f;
    int32_t active = 0;
    for (int32_t i = 0; i < num_agents; i++) {
        if (!meta[i].evacuated) {
            active++;
            float sp = (float)sqrt((double)(vel[i].x * vel[i].x + vel[i].y * vel[i].y));
            speed_sum += sp;
            lane_score += (vel[i].x * (float)meta[i].group_dir) / (sp + 0.1f);
        }
    }
    float lane_order = (active > 0) ? (lane_score / (float)active) : 1.0f;
    float mean_speed = (active > 0) ? (speed_sum / (float)active) : 0.0f;

    /* Quantize final positions & velocities into XXH64 */
    int32_t *q = (int32_t *)glorp_malloc((size_t)(num_agents * 4) * sizeof(int32_t));
    for (int32_t i = 0; i < num_agents; i++) {
        q[i * 4 + 0] = (int32_t)(pos[i].x * 1000.0f);
        q[i * 4 + 1] = (int32_t)(pos[i].y * 1000.0f);
        q[i * 4 + 2] = (int32_t)(vel[i].x * 1000.0f);
        q[i * 4 + 3] = (int32_t)(vel[i].y * 1000.0f);
    }
    uint64_t h = XXH64(q, (size_t)(num_agents * 4) * sizeof(int32_t), 0x48454C42494E47ULL);

    glorp_free(q);
    glorp_free(acc_next);
    glorp_free(acc);

    return CrowdResult{
        .evacuated_count = evacuated,
        .jam_clamp_events = jam_events,
        .lane_order_param = lane_order,
        .mean_speed = mean_speed,
        .state_hash = h,
    };
}

CrowdResult run_corridor_scenario(int32_t num_agents, int32_t steps, uint64_t seed) {
    const float corr_w = 24.0f;
    const float corr_h = 6.0f;

    WallSeg walls[2] = {
        { 0.0f, 0.0f, corr_w, 0.0f },
        { 0.0f, corr_h, corr_w, corr_h },
    };

    AgentVec4 *pos = (AgentVec4 *)glorp_malloc((size_t)num_agents * sizeof(AgentVec4));
    AgentVec4 *vel = (AgentVec4 *)glorp_malloc((size_t)num_agents * sizeof(AgentVec4));
    AgentMeta *meta = (AgentMeta *)glorp_malloc((size_t)num_agents * sizeof(AgentMeta));

    uint64_t rng = seed;
    for (int32_t i = 0; i < num_agents; i++) {
        float rx = (float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f;
        float ry = (float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f;
        int32_t dir = (i & 1) ? 1 : -1;
        pos[i] = { 0.8f + rx * (corr_w - 1.6f), 0.7f + ry * (corr_h - 1.4f), 0.0f, 0.0f };
        vel[i] = { (float)dir * 0.9f, 0.0f, 0.0f, 0.0f };
        meta[i] = {
            .radius = 0.26f + 0.03f * ((float)(i % 3)),
            .mass = 75.0f,
            .desired_speed = 1.35f + 0.12f * ((float)(i % 4)),
            .goal_x = pos[i].x + (float)dir * 8.0f,
            .goal_y = pos[i].y,
            .group_dir = dir,
            .evacuated = 0,
        };
    }

    SpatialGrid grid;
    grid.init(num_agents, 0.0f, 0.0f, corr_w, corr_h, 1.5f);
    CrowdResult res = simulate_crowd(pos, vel, meta, walls, 2, num_agents, steps,
                                     true, corr_w, corr_w + 5.0f, grid);

    glorp_free(grid.agent_next);
    glorp_free(grid.cell_head);
    glorp_free(meta);
    glorp_free(vel);
    glorp_free(pos);
    return res;
}

CrowdResult run_bottleneck_scenario(int32_t num_agents, int32_t steps, uint64_t seed) {
    /* Room [0..14] x [0..10] with narrow doorway exit at x=14, y in [4.35 .. 5.65] */
    WallSeg walls[5] = {
        { 0.0f, 0.0f, 14.0f, 0.0f },
        { 0.0f, 10.0f, 14.0f, 10.0f },
        { 0.0f, 0.0f, 0.0f, 10.0f },
        { 14.0f, 0.0f, 14.0f, 4.35f },
        { 14.0f, 5.65f, 14.0f, 10.0f },
    };

    AgentVec4 *pos = (AgentVec4 *)glorp_malloc((size_t)num_agents * sizeof(AgentVec4));
    AgentVec4 *vel = (AgentVec4 *)glorp_malloc((size_t)num_agents * sizeof(AgentVec4));
    AgentMeta *meta = (AgentMeta *)glorp_malloc((size_t)num_agents * sizeof(AgentMeta));

    uint64_t rng = seed;
    int32_t cols = 12;
    for (int32_t i = 0; i < num_agents; i++) {
        int32_t gx = i % cols;
        int32_t gy = i / cols;
        float jx = ((float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f - 0.5f) * 0.25f;
        float jy = ((float)(glorp_splitmix64(&rng) & 0xFFFFu) / 65536.0f - 0.5f) * 0.25f;
        pos[i] = { 1.8f + (float)gx * 0.85f + jx, 1.4f + (float)gy * 0.78f + jy, 0.0f, 0.0f };
        vel[i] = { 0.0f, 0.0f, 0.0f, 0.0f };
        meta[i] = {
            .radius = 0.26f + 0.02f * ((float)(i % 3)),
            .mass = 80.0f,
            .desired_speed = 2.15f,
            .goal_x = 17.5f,
            .goal_y = 5.0f,
            .group_dir = 1,
            .evacuated = 0,
        };
    }

    SpatialGrid grid;
    grid.init(num_agents, -1.0f, -1.0f, 20.0f, 12.0f, 1.5f);
    CrowdResult res = simulate_crowd(pos, vel, meta, walls, 5, num_agents, steps,
                                     false, 20.0f, 14.5f, grid);

    glorp_free(grid.agent_next);
    glorp_free(grid.cell_head);
    glorp_free(meta);
    glorp_free(vel);
    glorp_free(pos);
    return res;
}
