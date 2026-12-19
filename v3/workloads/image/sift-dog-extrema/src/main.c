#include "sift.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

/* Evaluates a rich multi-scale textured landmark scene at continuous world coords (wx, wy) */
static float sample_scene(float wx, float wy) {
    /* Multi-octave Perlin bedrock & ridge structures across scales */
    float n1 = stb_perlin_fbm_noise3(wx * 0.045f, wy * 0.045f, 0.35f, 2.02f, 0.52f, 4);
    float n2 = stb_perlin_ridge_noise3(wx * 0.085f, wy * 0.085f, 1.75f, 2.0f, 0.5f, 1.0f, 3);
    float val = 0.42f + 0.24f * n1 + 0.20f * n2;

    /* Deterministic grid of multi-scale Gaussian blobs & star corners (strong SIFT landmarks) */
    for (int gy = 0; gy < 5; gy++) {
        for (int gx = 0; gx < 5; gx++) {
            float cx = 28.0f + (float)gx * 48.0f + ((gy & 1) ? 14.0f : -6.0f);
            float cy = 28.0f + (float)gy * 48.0f + ((gx & 1) ? -8.0f : 10.0f);
            float dx = wx - cx;
            float dy = wy - cy;
            float r2 = dx * dx + dy * dy;
            float sig = 3.2f + (float)((gx * 3 + gy * 5) % 4) * 2.4f;
            if (r2 < 9.0f * sig * sig) {
                float sign = ((gx + gy) & 1) ? 1.0f : -1.0f;
                val += sign * 0.48f * expf(-r2 / (2.0f * sig * sig));
            }
        }
    }

    /* High-contrast rotated geometric fiducials */
    float rx = (wx - 128.0f) * 0.866f - (wy - 128.0f) * 0.5f;
    float ry = (wx - 128.0f) * 0.5f + (wy - 128.0f) * 0.866f;
    if (fabsf(rx) < 42.0f && fabsf(ry) < 42.0f) {
        int cx = (int)floorf((rx + 42.0f) / 14.0f);
        int cy = (int)floorf((ry + 42.0f) / 14.0f);
        if (((cx ^ cy) & 1) != 0) {
            val += 0.28f;
        } else {
            val -= 0.22f;
        }
    }

    return sift_clampf(val, 0.0f, 1.0f);
}

static SiftImage generate_reference_view(int w, int h) {
    SiftImage img = sift_image_alloc(w, h);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            img.data[(size_t)y * (size_t)w + (size_t)x] = sample_scene((float)x, (float)y);
        }
    }
    return img;
}

/* Generates a rotated (+11 deg), zoomed (1.08x), contrast-shifted query view of the same scene */
static SiftImage generate_transformed_query(int w, int h) {
    SiftImage img = sift_image_alloc(w, h);
    const float angle = 0.191986f; /* ~11 degrees */
    const float ca = cosf(angle) / 1.08f;
    const float sa = sinf(angle) / 1.08f;
    const float cx_q = (float)w * 0.5f;
    const float cy_q = (float)h * 0.5f;

    for (int y = 0; y < h; y++) {
        float dy = (float)y - cy_q;
        for (int x = 0; x < w; x++) {
            float dx = (float)x - cx_q;
            float wx = 128.0f + dx * ca - dy * sa;
            float wy = 128.0f + dx * sa + dy * ca;
            float v = sample_scene(wx, wy) * 0.92f + 0.04f;
            img.data[(size_t)y * (size_t)w + (size_t)x] = sift_clampf(v, 0.0f, 1.0f);
        }
    }
    return img;
}

static uint64_t hash_feature_set(uint64_t h, const SiftFeatureSet *fs) {
    h = glorp_fnv1a64_u64(h, (uint64_t)fs->count);
    h = glorp_fnv1a64_u64(h, fs->raw_extrema);
    h = glorp_fnv1a64_u64(h, fs->rejected_contrast);
    h = glorp_fnv1a64_u64(h, fs->rejected_edge);
    h = glorp_fnv1a64_u64(h, fs->rejected_interp);

    for (int i = 0; i < fs->count; i++) {
        const SiftKeypoint *kp = &fs->kps[i];
        int32_t qx = (int32_t)(kp->x * 16.0f + 0.5f);
        int32_t qy = (int32_t)(kp->y * 16.0f + 0.5f);
        int32_t qs = (int32_t)(kp->sigma * 64.0f + 0.5f);
        int32_t qa = (int32_t)(kp->angle * 256.0f);
        h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)qx << 32) | (uint32_t)qy);
        h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)qs << 32) | (uint32_t)qa);
        h = glorp_fnv1a64_bytes(h, kp->desc, SIFT_DESC_DIM);
    }
    return h;
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    /* 1. Build 4-octave Gaussian/DoG pyramid & extract SIFT features on 256x256 reference view */
    SiftImage ref_img = generate_reference_view(256, 256);
    SiftPyramid ref_pyr;
    sift_build_pyramid(&ref_img, &ref_pyr);

    SiftFeatureSet ref_fs;
    memset(&ref_fs, 0, sizeof(ref_fs));
    ref_fs.capacity = SIFT_MAX_KP;
    ref_fs.kps = (SiftKeypoint *)glorp_calloc(SIFT_MAX_KP, sizeof(SiftKeypoint));

    sift_detect_extrema(&ref_pyr, &ref_fs);
    sift_assign_orientations_and_descriptors(&ref_pyr, &ref_fs);

    /* 2. Build 4-octave pyramid & extract SIFT features on rotated/scaled 192x192 query view */
    SiftImage qry_img = generate_transformed_query(192, 192);
    SiftPyramid qry_pyr;
    sift_build_pyramid(&qry_img, &qry_pyr);

    SiftFeatureSet qry_fs;
    memset(&qry_fs, 0, sizeof(qry_fs));
    qry_fs.capacity = SIFT_MAX_KP;
    qry_fs.kps = (SiftKeypoint *)glorp_calloc(SIFT_MAX_KP, sizeof(SiftKeypoint));

    sift_detect_extrema(&qry_pyr, &qry_fs);
    sift_assign_orientations_and_descriptors(&qry_pyr, &qry_fs);

    /* 3. Match 128D SIFT descriptors via SIMD L2 distance & Lowe's 0.75 ratio test */
    SiftMatch *matches = (SiftMatch *)glorp_malloc(SIFT_MAX_KP * sizeof(SiftMatch));
    int n_matches = sift_match_descriptors(&qry_fs, &ref_fs, matches, SIFT_MAX_KP, 0.75f);

    /* 4. Deterministic FNV-1a64 checksum over both feature sets and verified ratio-test matches */
    uint64_t h = glorp_fnv1a64_init();
    h = hash_feature_set(h, &ref_fs);
    h = hash_feature_set(h, &qry_fs);
    h = glorp_fnv1a64_u64(h, (uint64_t)n_matches);
    for (int i = 0; i < n_matches; i++) {
        h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)matches[i].query_idx << 32) | (uint32_t)matches[i].train_idx);
        h = glorp_fnv1a64_u64(h, ((uint64_t)matches[i].dist1_sq << 32) | matches[i].dist2_sq);
    }
    return h;
}
