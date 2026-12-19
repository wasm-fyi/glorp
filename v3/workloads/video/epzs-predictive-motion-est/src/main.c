#include "epzs.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static void synth_video_frame_padded(uint8_t *dst_padded, int frame_idx) {
    /* Global camera pan + 3 independently translating textured blocks */
    float pan_x = (float)frame_idx * 3.25f;
    float pan_y = (float)frame_idx * 1.75f;

    for (int y = 0; y < FRAME_H; y++) {
        for (int x = 0; x < FRAME_W; x++) {
            float wx = (float)x - pan_x;
            float wy = (float)y - pan_y;

            /* Multi-frequency textured background */
            float bg = 110.0f
                + 38.0f * sinf(wx * 0.14f) * cosf(wy * 0.11f)
                + 22.0f * sinf((wx + wy) * 0.27f)
                + (float)(((int)(wx * 2.0f) ^ (int)(wy * 2.0f)) & 15);

            /* Moving object 1: diagonal block moving right-down */
            int o1x = 20 + frame_idx * 5;
            int o1y = 22 + frame_idx * 3;
            if (x >= o1x && x < o1x + 32 && y >= o1y && y < o1y + 28) {
                int lx = x - o1x;
                int ly = y - o1y;
                bg = 185.0f - (float)((lx * 3 + ly * 2) & 63);
                if (((lx >> 2) ^ (ly >> 2)) & 1) bg += 24.0f;
            }

            /* Moving object 2: vertical bar moving left */
            int o2x = 88 - frame_idx * 4;
            int o2y = 58 + frame_idx * 2;
            if (x >= o2x && x < o2x + 24 && y >= o2y && y < o2y + 32) {
                int lx = x - o2x;
                int ly = y - o2y;
                bg = 65.0f + (float)((lx * 5 + ly * 3) & 63);
            }

            int px = (int)(bg + 0.5f);
            if (px < 0) px = 0;
            if (px > 255) px = 255;
            dst_padded[(y + PAD) * PADDED_STRIDE + (x + PAD)] = (uint8_t)px;
        }
    }

    /* Clamp-extend border padding for [-SEARCH_RANGE, +SEARCH_RANGE] search */
    for (int y = 0; y < FRAME_H; y++) {
        int sy = y + PAD;
        uint8_t lp = dst_padded[sy * PADDED_STRIDE + PAD];
        uint8_t rp = dst_padded[sy * PADDED_STRIDE + PAD + FRAME_W - 1];
        memset(&dst_padded[sy * PADDED_STRIDE], lp, PAD);
        memset(&dst_padded[sy * PADDED_STRIDE + PAD + FRAME_W], rp, PAD);
    }
    for (int p = 0; p < PAD; p++) {
        memcpy(&dst_padded[p * PADDED_STRIDE], &dst_padded[PAD * PADDED_STRIDE], PADDED_STRIDE);
        memcpy(&dst_padded[(PAD + FRAME_H + p) * PADDED_STRIDE],
               &dst_padded[(PAD + FRAME_H - 1) * PADDED_STRIDE], PADDED_STRIDE);
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    epzs_mm_reset();

    uint8_t *cur_frame = (uint8_t *)glorp_malloc(PADDED_BYTES);
    uint8_t *ref_frame = (uint8_t *)glorp_malloc(PADDED_BYTES);
    EpzsResult *mv_hist[3];
    for (int i = 0; i < 3; i++) {
        mv_hist[i] = (EpzsResult *)glorp_malloc((size_t)NUM_MBS * sizeof(EpzsResult));
        memset(mv_hist[i], 0, (size_t)NUM_MBS * sizeof(EpzsResult));
    }

    /* Synthesize frame 0 and store into secondary memory64 */
    synth_video_frame_padded(ref_frame, 0);
    epzs_mm_store_ref(0, ref_frame, PADDED_BYTES);

    uint64_t digest = glorp_fnv1a64_init();

    for (int f = 1; f <= 4; f++) {
        synth_video_frame_padded(cur_frame, f);
        epzs_mm_load_ref((uint64_t)(f - 1), ref_frame, PADDED_BYTES);

        const EpzsResult *prev1 = (f >= 2) ? mv_hist[(f - 2) % 3] : NULL;
        const EpzsResult *prev2 = (f >= 3) ? mv_hist[(f - 3) % 3] : NULL;
        EpzsResult *cur_mvs = mv_hist[(f - 1) % 3];

        epzs_estimate_frame(cur_frame, ref_frame, prev1, prev2, cur_mvs, f >= 2, f >= 3);

        epzs_mm_store_ref((uint64_t)f, cur_frame, PADDED_BYTES);
        epzs_mm_store_mvs((uint64_t)(f - 1), cur_mvs, NUM_MBS);

        digest = epzs_mm_hash_mvs((uint64_t)(f - 1), NUM_MBS, digest);
        uint64_t xh = XXH64(cur_mvs, (size_t)NUM_MBS * sizeof(EpzsResult), (uint64_t)f);
        digest = glorp_fnv1a64_u64(digest, xh);
    }

    return digest;
}
