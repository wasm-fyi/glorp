#include "obb.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

static uint64_t hash_nms_output(uint64_t h, const NmsOutput *out) {
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)out->count);
    h = glorp_fnv1a64_u64(h, XXH64(out->kept_indices, (size_t)out->count * sizeof(int32_t), 0x9E3779B97F4A7C15ULL));

    int32_t *qscores = (int32_t *)glorp_malloc(((size_t)out->count + 4) * sizeof(int32_t));
    v128_t vscale = wasm_f32x4_splat(100000.0f);
    int32_t i = 0;
    for (; i + 4 <= out->count; i += 4) {
        v128_t vs = wasm_v128_load(&out->kept_scores[i]);
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vs, vscale));
        wasm_v128_store(&qscores[i], qi);
    }
    for (; i < out->count; i++) {
        qscores[i] = (int32_t)(out->kept_scores[i] * 100000.0f);
    }
    h = glorp_fnv1a64_u64(h, XXH64(qscores, (size_t)out->count * sizeof(int32_t), 0x517CC1B727220A95ULL));
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    ObbBox *gt = (ObbBox *)glorp_malloc((size_t)NUM_GT * sizeof(ObbBox));
    ObbBox *cands = (ObbBox *)glorp_malloc((size_t)NUM_BOXES * sizeof(ObbBox));

    generate_detection_scene(0x4F42425F4E4D5331ULL, gt, NUM_GT, cands, NUM_BOXES);

    /* Self-check 1: identical rotated box has IoU 1.0 */
    ObbBox sq_a = { 100.0f, 100.0f, 20.0f, 20.0f, 0.0f, 1.0f, 0, 0, {0}, {0}, 0, 0, 0, 0 };
    ObbBox sq_b = { 100.0f, 100.0f, 20.0f, 20.0f, 0.78539816f, 1.0f, 0, 0, {0}, {0}, 0, 0, 0, 0 };
    obb_prepare(&sq_a);
    obb_prepare(&sq_b);
    float sq_iou = obb_polygon_iou(&sq_a, &sq_b);
    /* Exact area of two concentric unit squares rotated by 45 deg: 1 / (2 - (2*sqrt(2)-2)) = 0.70710678 */
    if (fabsf(sq_iou - 0.70710678f) > 1e-3f) {
        return 0xDEAD0001ULL;
    }

    NmsOutput hard45, hard60, soft_nms, agnostic;
    hard45.kept_indices = (int32_t *)glorp_malloc((size_t)NUM_BOXES * sizeof(int32_t));
    hard45.kept_scores = (float *)glorp_malloc((size_t)NUM_BOXES * sizeof(float));
    hard60.kept_indices = (int32_t *)glorp_malloc((size_t)NUM_BOXES * sizeof(int32_t));
    hard60.kept_scores = (float *)glorp_malloc((size_t)NUM_BOXES * sizeof(float));
    soft_nms.kept_indices = (int32_t *)glorp_malloc((size_t)NUM_BOXES * sizeof(int32_t));
    soft_nms.kept_scores = (float *)glorp_malloc((size_t)NUM_BOXES * sizeof(float));
    agnostic.kept_indices = (int32_t *)glorp_malloc((size_t)NUM_BOXES * sizeof(int32_t));
    agnostic.kept_scores = (float *)glorp_malloc((size_t)NUM_BOXES * sizeof(float));

    run_hard_nms(cands, NUM_BOXES, 0.45f, true, &hard45);
    run_hard_nms(cands, NUM_BOXES, 0.60f, true, &hard60);
    run_soft_nms_gaussian(cands, NUM_BOXES, 0.50f, 0.15f, &soft_nms);
    run_hard_nms(cands, NUM_BOXES, 0.50f, false, &agnostic);

    float p45 = 0.0f, r45 = 0.0f;
    float p60 = 0.0f, r60 = 0.0f;
    evaluate_pr(gt, NUM_GT, cands, &hard45, 0.50f, &p45, &r45);
    evaluate_pr(gt, NUM_GT, cands, &hard60, 0.50f, &p60, &r60);

    uint64_t h = glorp_fnv1a64_init();
    h = hash_nms_output(h, &hard45);
    h = hash_nms_output(h, &hard60);
    h = hash_nms_output(h, &soft_nms);
    h = hash_nms_output(h, &agnostic);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)(p45 * 100000.0f));
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)(r45 * 100000.0f));
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)(p60 * 100000.0f));
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)(r60 * 100000.0f));
    return h;
}
