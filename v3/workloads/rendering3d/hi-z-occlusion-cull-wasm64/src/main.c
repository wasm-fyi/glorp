#include "hiz.h"

static inline uint64_t splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static inline float rand_f32(uint64_t *state, float lo, float hi) {
    uint32_t u = (uint32_t)(splitmix64(state) >> 40);
    float t = (float)u * (1.0f / 16777216.0f);
    return lo + t * (hi - lo);
}

static inline uint64_t fnv1a64_u64(uint64_t h, uint64_t v) {
    h ^= v;
    h *= 1099511628211ULL;
    return h;
}

static HiZPyramid g_pyr;
static Aabb g_occluders[36];
static Aabb g_candidates[512];

static void build_scene(void) {
    uint64_t rng = 0x48495A4F43434C31ULL;

    /* 0..3: large ground and corridor bastion walls */
    g_occluders[0] = (Aabb){ { -40.0f, -1.0f, -40.0f }, { 40.0f, 0.0f, 40.0f } };
    g_occluders[1] = (Aabb){ { -10.0f,  0.0f,  -8.0f }, { 10.0f, 8.0f, -6.5f } };
    g_occluders[2] = (Aabb){ { -16.0f,  0.0f, -18.0f }, { -4.0f, 10.0f, -15.5f } };
    g_occluders[3] = (Aabb){ {   4.0f,  0.0f, -18.0f }, { 16.0f, 10.0f, -15.5f } };

    for (int i = 4; i < 36; i++) {
        float cx = rand_f32(&rng, -24.0f, 24.0f);
        float cz = rand_f32(&rng, -30.0f, 2.0f);
        float hw = rand_f32(&rng, 1.2f, 3.8f);
        float hd = rand_f32(&rng, 1.2f, 3.8f);
        float h  = rand_f32(&rng, 2.5f, 11.0f);
        g_occluders[i] = (Aabb){ { cx - hw, 0.0f, cz - hd }, { cx + hw, h, cz + hd } };
    }

    /* Candidate 0: deliberately tucked strictly behind wall #1 relative to front camera */
    g_candidates[0] = (Aabb){ { -2.0f, 1.0f, -12.0f }, { 2.0f, 4.0f, -10.0f } };
    /* Candidate 1: deliberately placed in clear foreground in front of all occluders */
    g_candidates[1] = (Aabb){ { -1.2f, 1.5f,   4.0f }, { 1.2f, 3.5f,   5.5f } };

    for (int i = 2; i < 512; i++) {
        float cx = rand_f32(&rng, -26.0f, 26.0f);
        float cy = rand_f32(&rng,   0.2f,  7.5f);
        float cz = rand_f32(&rng, -32.0f, 16.0f);
        float r  = rand_f32(&rng,   0.35f, 1.6f);
        g_candidates[i] = (Aabb){ { cx - r, cy - r * 0.5f, cz - r }, { cx + r, cy + r, cz + r } };
    }
}

uint64_t benchmark(void) {
    hiz_init(&g_pyr);
    build_scene();

    static const Vec3 cam_eyes[4] = {
        {  0.0f, 3.5f, 10.0f },
        {  8.0f, 5.0f, 12.0f },
        { -9.0f, 4.0f,  8.0f },
        {  2.0f, 9.0f, 18.0f }
    };
    static const Vec3 cam_targets[4] = {
        {  0.0f, 2.5f, -12.0f },
        { -2.0f, 3.0f, -10.0f },
        {  2.0f, 2.5f, -12.0f },
        {  0.0f, 2.0f,  -8.0f }
    };

    Mat4 proj = mat4_perspective(1.04719755f, 1.0f, 0.5f, 80.0f);
    uint64_t h = 14695981039346656037ULL;

    for (int view = 0; view < 4; view++) {
        Mat4 v = mat4_look_at(cam_eyes[view], cam_targets[view], (Vec3){ 0.0f, 1.0f, 0.0f });
        Mat4 vp = mat4_mul(&proj, &v);

        hiz_clear(&g_pyr);
        for (int i = 0; i < 36; i++) {
            hiz_rasterize_box(&g_pyr, &vp, &g_occluders[i]);
        }
        hiz_build_pyramid(&g_pyr);

        if (view == 0) {
            /* Invariant check for view 0 */
            if (hiz_test_aabb(&g_pyr, &vp, &g_candidates[0]) != CULL_OCCLUDED) return 0xDEAD0001ULL;
            if (hiz_test_aabb(&g_pyr, &vp, &g_candidates[1]) != CULL_VISIBLE)  return 0xDEAD0002ULL;
        }

        uint32_t vis_cnt = 0, frus_cnt = 0, occ_cnt = 0;
        for (int i = 0; i < 512; i++) {
            CullResult res = hiz_test_aabb(&g_pyr, &vp, &g_candidates[i]);
            if (res == CULL_VISIBLE) vis_cnt++;
            else if (res == CULL_FRUSTUM) frus_cnt++;
            else occ_cnt++;
            h = fnv1a64_u64(h, ((uint64_t)i << 8) | (uint64_t)res);
        }

        h = fnv1a64_u64(h, ((uint64_t)vis_cnt << 32) | ((uint64_t)occ_cnt << 16) | (uint64_t)frus_cnt);

        /* Fold quantized mip pyramid levels into checksum */
        for (int lvl = 0; lvl < HIZ_LEVELS; lvl++) {
            int n = g_pyr.widths[lvl] * g_pyr.heights[lvl];
            int stride = n > 64 ? (n / 64) : 1;
            for (int k = 0; k < n; k += stride) {
                uint32_t q = (uint32_t)(g_pyr.levels[lvl][k] * 65535.0f + 0.5f);
                h = fnv1a64_u64(h, ((uint64_t)lvl << 20) | (uint64_t)q);
            }
        }
    }

    return h;
}
