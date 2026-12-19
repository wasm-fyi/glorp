#include "kcf.hpp"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Fft2DPlan plan;
    fft2d_init(&plan);

    float *frame = (float *)glorp_malloc(VIDEO_PIXELS * sizeof(float));
    KcfTracker tr1, tr2;

    uint64_t digest = glorp_fnv1a64_init();
    double iou1_sum = 0.0;
    double iou2_sum = 0.0;

    for (int f = 0; f < NUM_FRAMES; f++) {
        BBox gt1, gt2;
        synth_video_frame(f, frame, &gt1, &gt2);

        if (f == 0) {
            kcf_init(&tr1, &plan, frame, gt1);
            kcf_init(&tr2, &plan, frame, gt2);
        } else {
            float psr1 = 0.0f, psr2 = 0.0f;
            float s1 = kcf_update(&tr1, &plan, frame, &psr1);
            float s2 = kcf_update(&tr2, &plan, frame, &psr2);
            float iou1 = compute_bbox_iou(tr1.roi, gt1);
            float iou2 = compute_bbox_iou(tr2.roi, gt2);
            iou1_sum += (double)iou1;
            iou2_sum += (double)iou2;

            uint32_t q1 = (uint32_t)((int32_t)(tr1.roi.cx * 16.0f)) ^ ((uint32_t)((int32_t)(tr1.roi.cy * 16.0f)) << 16);
            uint32_t q2 = (uint32_t)((int32_t)(tr2.roi.cx * 16.0f)) ^ ((uint32_t)((int32_t)(tr2.roi.cy * 16.0f)) << 16);
            digest = glorp_fnv1a64_u64(digest, ((uint64_t)q1 << 32) | (uint64_t)q2);
            digest = glorp_fnv1a64_u64(digest, (uint64_t)((int64_t)(s1 * 1000.0f) + (int64_t)(s2 * 1000.0f)));
            digest = glorp_fnv1a64_u64(digest, (uint64_t)((int64_t)(psr1 * 100.0f) ^ (int64_t)(psr2 * 100.0f)));
        }
    }

    uint64_t alpha_h1 = XXH64(tr1.alpha_hat, KCF_AREA * sizeof(kiss_fft_cpx), 0x4b434631ULL);
    uint64_t alpha_h2 = XXH64(tr2.alpha_hat, KCF_AREA * sizeof(kiss_fft_cpx), 0x4b434632ULL);
    digest = glorp_fnv1a64_u64(digest, alpha_h1);
    digest = glorp_fnv1a64_u64(digest, alpha_h2);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(iou1_sum * 1000.0));
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(iou2_sum * 1000.0));
    return digest;
}
