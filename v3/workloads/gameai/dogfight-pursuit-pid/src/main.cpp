#include "kinematics.hpp"
#include "guidance.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include "math.h"

static FighterState make_fighter(Vec3 pos, Vec3 vel, Quat orient, int32_t team) {
    FighterState f{};
    f.pos = pos;
    f.vel = vel;
    f.orient = quat_normalize(orient);
    f.speed = v3_len(vel);
    f.throttle = 0.88f;
    f.specific_energy = pos.z + (f.speed * f.speed) / (2.0f * 9.80665f);
    f.team = team;
    f.mode = TacticalMode::InterceptLead;
    f.min_range_seen = 1e9f;
    f.pid_roll  = {5.8f, 0.25f, 0.42f, 0.0f, 0.0f, 0.0f, 2.5f};
    f.pid_pitch = {4.6f, 0.30f, 0.38f, 0.0f, 0.0f, 0.0f, 2.0f};
    f.pid_yaw   = {3.2f, 0.15f, 0.25f, 0.0f, 0.0f, 0.0f, 1.5f};
    return f;
}

static inline int32_t sat_i32(float v) {
    return __builtin_wasm_trunc_saturate_s_i32_f32(v);
}

static uint64_t run_engagement(int32_t scenario_id, int32_t num_fighters, int32_t steps, uint64_t seed_hash) {
    FighterState *fighters = (FighterState *)glorp_calloc((size_t)num_fighters, sizeof(FighterState));
    if (!fighters) return seed_hash ^ 0xBADULL;

    if (scenario_id == 0) {
        /* 1v1 Head-on neutral merge */
        fighters[0] = make_fighter({0.0f, 0.0f, 4500.0f}, {245.0f, 0.0f, 0.0f}, {1.0f, 0.0f, 0.0f, 0.0f}, 0);
        fighters[1] = make_fighter({3200.0f, 350.0f, 4650.0f}, {-240.0f, 20.0f, 0.0f}, {0.0f, 0.0f, 0.0f, 1.0f}, 1);
    } else if (scenario_id == 1) {
        /* 1v1 Defensive high-aspect barrel-roll break */
        fighters[0] = make_fighter({0.0f, 0.0f, 3800.0f}, {260.0f, 0.0f, 0.0f}, {1.0f, 0.0f, 0.0f, 0.0f}, 0);
        fighters[1] = make_fighter({950.0f, 110.0f, 3860.0f}, {220.0f, 15.0f, 0.0f}, {0.99f, 0.0f, 0.0f, 0.14f}, 1);
    } else {
        /* 2v2 Mutual-support bracket */
        fighters[0] = make_fighter({-400.0f, -600.0f, 5200.0f}, {240.0f, 30.0f, 0.0f}, {0.99f, 0.0f, 0.0f, 0.08f}, 0);
        fighters[1] = make_fighter({-450.0f, 650.0f, 5350.0f}, {240.0f, -25.0f, 0.0f}, {0.99f, 0.0f, 0.0f, -0.06f}, 0);
        fighters[2] = make_fighter({3400.0f, -450.0f, 5100.0f}, {-235.0f, 20.0f, 0.0f}, {0.0f, 0.0f, 0.0f, 1.0f}, 1);
        fighters[3] = make_fighter({3500.0f, 550.0f, 5400.0f}, {-235.0f, -35.0f, 0.0f}, {0.0f, 0.0f, 0.0f, 1.0f}, 1);
    }

    constexpr float DT = 1.0f / 60.0f;
    uint64_t h = seed_hash;

    for (int32_t s = 0; s < steps; s++) {
        GuidanceCmd cmds[4];
        for (int32_t i = 0; i < num_fighters; i++) {
            /* Select nearest enemy target */
            int32_t best_t = -1;
            float best_d2 = 1e30f;
            for (int32_t j = 0; j < num_fighters; j++) {
                if (fighters[j].team == fighters[i].team) continue;
                Vec3 d = v3_sub(fighters[j].pos, fighters[i].pos);
                float d2 = v3_dot(d, d);
                if (d2 < best_d2) {
                    best_d2 = d2;
                    best_t = j;
                }
            }
            cmds[i] = compute_pn_guidance(fighters[i], fighters[best_t], DT);
        }

        for (int32_t i = 0; i < num_fighters; i++) {
            integrate_fighter_step(
                fighters[i],
                cmds[i].roll_rate,
                cmds[i].pitch_rate,
                cmds[i].yaw_rate,
                cmds[i].throttle,
                DT
            );
        }

        batch_update_aerodynamics_simd(fighters, num_fighters);

        if ((s & 31) == 31) {
            int32_t snap[16];
            for (int32_t i = 0; i < num_fighters; i++) {
                snap[i * 4 + 0] = sat_i32(fighters[i].pos.x * 10.0f);
                snap[i * 4 + 1] = sat_i32(fighters[i].pos.y * 10.0f);
                snap[i * 4 + 2] = sat_i32(fighters[i].pos.z * 10.0f);
                snap[i * 4 + 3] = sat_i32(fighters[i].specific_energy * 10.0f);
            }
            h = XXH64(snap, (size_t)(num_fighters * 4) * sizeof(int32_t), h);
        }
    }

    int32_t finals[16];
    for (int32_t i = 0; i < num_fighters; i++) {
        finals[i * 4 + 0] = sat_i32(fighters[i].wez_time * 1000.0f);
        finals[i * 4 + 1] = sat_i32(fighters[i].min_range_seen * 10.0f);
        finals[i * 4 + 2] = sat_i32(fighters[i].speed * 100.0f);
        finals[i * 4 + 3] = (int32_t)fighters[i].mode;
    }
    h = XXH64(finals, (size_t)(num_fighters * 4) * sizeof(int32_t), h);
    glorp_free(fighters);
    return h;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t digest = 0x517CC1B727220A95ULL;
    digest = run_engagement(0, 2, 640, digest);
    digest = run_engagement(1, 2, 640, digest);
    digest = run_engagement(2, 4, 720, digest);
    return digest;
}
