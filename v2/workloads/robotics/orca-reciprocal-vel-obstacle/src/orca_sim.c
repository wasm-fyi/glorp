#include "orca.h"
#include <math.h>
#include <wasm_simd128.h>

static void sync_soa_positions(OrcaWorld *w) {
    for (int i = 0; i < w->num_agents; ++i) {
        w->pos_x[i] = w->agents[i].pos.x;
        w->pos_y[i] = w->agents[i].pos.y;
    }
}

void orca_world_init(OrcaWorld *w) {
    w->num_agents = MAX_AGENTS;
    w->num_pillars = MAX_PILLARS;
    w->min_pair_clearance = 100.0f;

    /* 96 agents arranged on a 24m-radius circle swapping antipodal positions */
    const float pi2 = 6.28318530717958647692f;
    for (int i = 0; i < 96; ++i) {
        float ang = (pi2 * (float)i) / 96.0f;
        float r = 24.0f + ((i & 1) ? 1.5f : -1.5f);
        Agent *a = &w->agents[i];
        a->pos = (Vec2){r * cosf(ang), r * sinf(ang)};
        a->goal = (Vec2){-r * cosf(ang), -r * sinf(ang)};
        a->vel = (Vec2){0.0f, 0.0f};
        a->pref_vel = (Vec2){0.0f, 0.0f};
        a->new_vel = (Vec2){0.0f, 0.0f};
        a->radius = 0.55f;
        a->max_speed = 2.4f;
        a->neighbor_dist = 8.5f;
        a->time_horizon = 2.8f;
    }

    /* 32 agents in 2 opposing corridor streams cutting across the center */
    for (int i = 96; i < MAX_AGENTS; ++i) {
        int idx = i - 96;
        int side = idx & 1;
        int lane = idx >> 1;
        float y = -7.5f + (float)lane * 1.0f;
        float x = side ? -18.0f : 18.0f;
        Agent *a = &w->agents[i];
        a->pos = (Vec2){x, y};
        a->goal = (Vec2){-x, y};
        a->vel = (Vec2){0.0f, 0.0f};
        a->pref_vel = (Vec2){0.0f, 0.0f};
        a->new_vel = (Vec2){0.0f, 0.0f};
        a->radius = 0.52f;
        a->max_speed = 2.2f;
        a->neighbor_dist = 8.5f;
        a->time_horizon = 2.8f;
    }

    /* Static cylindrical pillars inside the arena */
    w->pillars[0] = (PillarObstacle){{-6.5f, 4.5f}, 1.6f};
    w->pillars[1] = (PillarObstacle){{6.5f, -4.5f}, 1.6f};
    w->pillars[2] = (PillarObstacle){{-5.0f, -6.0f}, 1.4f};
    w->pillars[3] = (PillarObstacle){{5.0f, 6.0f}, 1.4f};
    w->pillars[4] = (PillarObstacle){{0.0f, 10.5f}, 1.5f};
    w->pillars[5] = (PillarObstacle){{0.0f, -10.5f}, 1.5f};

    sync_soa_positions(w);
}

static void add_disc_orca_line(Vec2 rel_pos, Vec2 rel_vel, float combined_radius,
                               float inv_tau, Vec2 agent_vel, float weight,
                               OrcaLine *out_line) {
    float dist_sq = v2_abs_sq(rel_pos);
    float combined_r_sq = combined_radius * combined_radius;
    Vec2 u;
    Vec2 direction;

    if (dist_sq > combined_r_sq) {
        Vec2 w = v2_sub(rel_vel, v2_scale(rel_pos, inv_tau));
        float w_len_sq = v2_abs_sq(w);
        float dot_wp = v2_dot(w, rel_pos);

        if (dot_wp < 0.0f && dot_wp * dot_wp > combined_r_sq * w_len_sq) {
            float w_len = sqrtf(w_len_sq);
            Vec2 unit_w = (w_len > ORCA_EPSILON) ? v2_scale(w, 1.0f / w_len) : (Vec2){1.0f, 0.0f};
            direction = (Vec2){unit_w.y, -unit_w.x};
            u = v2_scale(unit_w, combined_radius * inv_tau - w_len);
        } else {
            float leg = sqrtf(dist_sq - combined_r_sq);
            if (v2_det(rel_pos, w) > 0.0f) {
                direction = (Vec2){
                    (rel_pos.x * leg - rel_pos.y * combined_radius) / dist_sq,
                    (rel_pos.x * combined_radius + rel_pos.y * leg) / dist_sq
                };
            } else {
                direction = (Vec2){
                    -(rel_pos.x * leg + rel_pos.y * combined_radius) / dist_sq,
                    -(-rel_pos.x * combined_radius + rel_pos.y * leg) / dist_sq
                };
            }
            float dot_vd = v2_dot(rel_vel, direction);
            u = v2_sub(v2_scale(direction, dot_vd), rel_vel);
        }
    } else {
        float inv_dt_col = 1.0f / 0.12f;
        Vec2 w = v2_sub(rel_vel, v2_scale(rel_pos, inv_dt_col));
        float w_len = sqrtf(v2_abs_sq(w));
        Vec2 unit_w = (w_len > ORCA_EPSILON) ? v2_scale(w, 1.0f / w_len) : (Vec2){1.0f, 0.0f};
        direction = (Vec2){unit_w.y, -unit_w.x};
        u = v2_scale(unit_w, combined_radius * inv_dt_col - w_len);
    }

    out_line->direction = direction;
    out_line->point = v2_add(agent_vel, v2_scale(u, weight));
}

void orca_world_step(OrcaWorld *w, float dt) {
    int n = w->num_agents;
    float inv_dt = 1.0f / dt;

    /* Update preferred velocity toward each agent's goal */
    for (int i = 0; i < n; ++i) {
        Agent *a = &w->agents[i];
        Vec2 to_goal = v2_sub(a->goal, a->pos);
        float d2 = v2_abs_sq(to_goal);
        if (d2 > 1e-6f) {
            float d = sqrtf(d2);
            float speed = (d < a->max_speed * 2.0f) ? (d * 0.5f) : a->max_speed;
            if (speed > a->max_speed) speed = a->max_speed;
            a->pref_vel = v2_scale(to_goal, speed / d);
        } else {
            a->pref_vel = (Vec2){0.0f, 0.0f};
        }
    }

    for (int i = 0; i < n; ++i) {
        Agent *a = &w->agents[i];
        OrcaLine lines[MAX_ORCA_LINES];
        int num_lines = 0;

        /* 1. Static pillar ORCA constraints (full responsibility weight = 1.0) */
        float inv_tau_obst = 1.0f / 2.2f;
        for (int p = 0; p < w->num_pillars && num_lines < MAX_ORCA_LINES; ++p) {
            Vec2 rel_pos = v2_sub(w->pillars[p].center, a->pos);
            float combined_r = a->radius + w->pillars[p].radius;
            float max_range = a->neighbor_dist + w->pillars[p].radius;
            if (v2_abs_sq(rel_pos) < max_range * max_range) {
                add_disc_orca_line(rel_pos, a->vel, combined_r, inv_tau_obst,
                                   a->vel, 1.0f, &lines[num_lines++]);
            }
        }
        int num_obst_lines = num_lines;

        /* 2. SIMD128 4-wide neighbor distance filtering across all agents */
        v128_t v_ax = wasm_f32x4_splat(a->pos.x);
        v128_t v_ay = wasm_f32x4_splat(a->pos.y);
        v128_t v_nd2 = wasm_f32x4_splat(a->neighbor_dist * a->neighbor_dist);
        float inv_tau = 1.0f / a->time_horizon;

        for (int j = 0; j < n && num_lines < MAX_ORCA_LINES; j += 4) {
            v128_t v_bx = wasm_v128_load(&w->pos_x[j]);
            v128_t v_by = wasm_v128_load(&w->pos_y[j]);
            v128_t dx = wasm_f32x4_sub(v_bx, v_ax);
            v128_t dy = wasm_f32x4_sub(v_by, v_ay);
            v128_t d2 = wasm_f32x4_add(wasm_f32x4_mul(dx, dx), wasm_f32x4_mul(dy, dy));
            int mask = wasm_i32x4_bitmask(wasm_f32x4_lt(d2, v_nd2));
            if (mask == 0) continue;

            for (int lane = 0; lane < 4 && num_lines < MAX_ORCA_LINES; ++lane) {
                if ((mask & (1 << lane)) == 0) continue;
                int jj = j + lane;
                if (jj == i) continue;

                Agent *b = &w->agents[jj];
                Vec2 rel_pos = v2_sub(b->pos, a->pos);
                float dist = sqrtf(v2_abs_sq(rel_pos));
                float clearance = dist - (a->radius + b->radius);
                if (clearance < w->min_pair_clearance) {
                    w->min_pair_clearance = clearance;
                }

                Vec2 rel_vel = v2_sub(a->vel, b->vel);
                float combined_r = a->radius + b->radius;
                float weight = (v2_abs_sq(rel_pos) > combined_r * combined_r) ? 0.5f : 0.5f;
                (void)inv_dt;
                add_disc_orca_line(rel_pos, rel_vel, combined_r, inv_tau,
                                   a->vel, weight, &lines[num_lines++]);
            }
        }

        int line_fail = orca_solve_lp2(lines, num_lines, a->max_speed, a->pref_vel, 0, &a->new_vel);
        if (line_fail < num_lines) {
            orca_solve_lp3(lines, num_lines, num_obst_lines, line_fail, a->max_speed, &a->new_vel);
        }
    }

    /* Synchronous position integration */
    for (int i = 0; i < n; ++i) {
        Agent *a = &w->agents[i];
        a->vel = a->new_vel;
        a->pos = v2_add(a->pos, v2_scale(a->vel, dt));
    }
    sync_soa_positions(w);
}
