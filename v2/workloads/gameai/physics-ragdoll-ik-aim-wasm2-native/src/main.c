#include "ik.h"
#include "glorp_shim.h"
#include <math.h>

static uint64_t hash_chain(uint64_t h, const IKChain* ch) {
    for (int j = 0; j <= ch->num_bones; ++j) {
        int32_t qx = (int32_t)(ch->joints[j].x * 1024.0f);
        int32_t qy = (int32_t)(ch->joints[j].y * 1024.0f);
        int32_t qz = (int32_t)(ch->joints[j].z * 1024.0f);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)qx);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)qy);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)qz);
    }
    return h;
}

static uint64_t verify_kats(uint32_t* err_code) {
    uint64_t h = glorp_fnv1a64_init();
    const float lens[3] = {1.0f, 1.0f, 1.0f};
    const float cones[3] = {90.0f, 90.0f, 90.0f};

    // 1. Reachable 3-bone FABRIK convergence + bone length preservation
    IKChain ch1;
    ik_chain_init(&ch1, v3(0.0f, 0.0f, 0.0f), 3, lens, cones, v3(1.0f, 0.0f, 0.0f));
    Vec3 tgt1 = v3(1.5f, 1.4f, 0.6f);
    solve_fabrik(&ch1, tgt1, 32, 1e-4f, false);
    float e1 = v3_len(v3_sub(ch1.joints[3], tgt1));
    if (e1 > 1e-3f) { *err_code = 110000 + (uint32_t)(e1 * 10000.0f); return 0; }
    if (ik_max_length_error(&ch1) > 1e-4f) { *err_code = 12; return 0; }
    if (v3_len(ch1.joints[0]) > 1e-5f) { *err_code = 13; return 0; }
    h = hash_chain(h, &ch1);

    // 2. Reachable 3-bone CCD convergence + bone length preservation
    IKChain ch2;
    ik_chain_init(&ch2, v3(0.0f, 0.0f, 0.0f), 3, lens, cones, v3(1.0f, 0.0f, 0.0f));
    solve_ccd(&ch2, tgt1, 64, 1e-4f, 1.0f);
    float e2 = v3_len(v3_sub(ch2.joints[3], tgt1));
    if (e2 > 2e-3f) { *err_code = 210000 + (uint32_t)(e2 * 10000.0f); return 0; }
    if (ik_max_length_error(&ch2) > 1e-4f) { *err_code = 22; return 0; }
    h = hash_chain(h, &ch2);

    // 3. Angular cone limit enforcement on unreachable target
    const float tight_cones[3] = {45.0f, 45.0f, 45.0f};
    IKChain ch3;
    ik_chain_init(&ch3, v3(0.0f, 0.0f, 0.0f), 3, lens, tight_cones, v3(0.0f, 1.0f, 0.0f));
    solve_fabrik(&ch3, v3(8.0f, 0.0f, 0.0f), 16, 1e-4f, true);
    Vec3 d0 = v3_norm(v3_sub(ch3.joints[1], ch3.joints[0]));
    Vec3 d1 = v3_norm(v3_sub(ch3.joints[2], ch3.joints[1]));
    if (v3_dot(d0, ch3.root_dir) < ch3.cone_cos[0] - 1e-3f) { *err_code = 31; return 0; }
    if (v3_dot(d1, d0) < ch3.cone_cos[1] - 1e-3f) { *err_code = 32; return 0; }
    if (ik_max_length_error(&ch3) > 1e-4f) { *err_code = 33; return 0; }
    h = hash_chain(h, &ch3);

    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint32_t kat_err = 0;
    uint64_t checksum = verify_kats(&kat_err);
    if (checksum == 0) return 0xDEAD00000000ULL | kat_err;

    CreatureRig rig;
    creature_init(&rig);

    const Vec3 vel = v3(0.25f, 0.0f, 1.15f);
    for (int step = 0; step < 96; ++step) {
        float t = (float)step * 0.05f;
        Vec3 aim = v3(
            rig.body_pos.x + 1.2f * sinf(t * 1.3f),
            rig.body_pos.y + 0.55f + 0.25f * cosf(t * 2.1f),
            rig.body_pos.z + 2.1f
        );
        float foot_err = 0.0f;
        float aim_err = 0.0f;
        creature_step_gait(&rig, 0.05f, vel, aim, &foot_err, &aim_err);

        // Enforce strict bone-length preservation invariant on every limb and spine every frame
        for (int l = 0; l < 4; ++l) {
            if (ik_max_length_error(&rig.legs[l]) > 1e-3f) {
                return 0xDEAD0002ULL;
            }
        }
        if (ik_max_length_error(&rig.spine) > 1e-3f) {
            return 0xDEAD0003ULL;
        }

        if ((step & 7) == 7) {
            for (int l = 0; l < 4; ++l) {
                checksum = hash_chain(checksum, &rig.legs[l]);
            }
            checksum = hash_chain(checksum, &rig.spine);
            checksum = glorp_fnv1a64_u64(checksum, (uint64_t)(int32_t)(foot_err * 4096.0f));
            checksum = glorp_fnv1a64_u64(checksum, (uint64_t)(int32_t)(aim_err * 4096.0f));
        }
    }

    return checksum;
}
