#include "glorp_shim.h"
#include "interp_simd.h"
#include "xxhash.h"
#include <stdint.h>

#define PAD 8
#define PADDED_W (FRAME_W + PAD * 2)
#define PADDED_H (FRAME_H + PAD * 2)

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *ref_buf = (uint8_t *)glorp_malloc((size_t)(PADDED_W * PADDED_H));
    uint8_t *cur_buf = (uint8_t *)glorp_malloc((size_t)(PADDED_W * PADDED_H));
    uint8_t *ref_plane = ref_buf + PAD * PADDED_W + PAD;
    uint8_t *cur_plane = cur_buf + PAD * PADDED_W + PAD;

    uint8_t pred_hevc[BLK_W * BLK_H] __attribute__((aligned(16)));
    uint8_t pred_h264[BLK_W * BLK_H] __attribute__((aligned(16)));
    int16_t strip_buf[24 * BLK_W] __attribute__((aligned(16)));

    uint64_t hash = 14695981039346656037ULL;

    /* Evaluate two target subpixel shifts: (1.75, -0.50) and (-2.25, 1.25) */
    const float shifts[2][2] = {
        { 1.75f, -0.50f },
        { -2.25f, 1.25f }
    };

    synthesize_luma_plane(ref_plane, PADDED_W, FRAME_W, FRAME_H, 0.0f, 0.0f);

    for (int s = 0; s < 2; ++s) {
        synthesize_luma_plane(cur_plane, PADDED_W, FRAME_W, FRAME_H, shifts[s][0], shifts[s][1]);

        int ix_guess = (int)(shifts[s][0] >= 0 ? shifts[s][0] : shifts[s][0] - 0.99f);
        int iy_guess = (int)(shifts[s][1] >= 0 ? shifts[s][1] : shifts[s][1] - 0.99f);

        for (int by = 0; by < FRAME_H; by += BLK_H) {
            for (int bx = 0; bx < FRAME_W; bx += BLK_W) {
                const uint8_t *cur_blk = cur_plane + by * PADDED_W + bx;
                const uint8_t *ref_blk = ref_plane + (by - iy_guess) * PADDED_W + (bx - ix_guess);

                uint32_t best_hevc_sad = 0xffffffffu;
                uint32_t best_h264_sad = 0xffffffffu;
                int best_pos = 0;

                for (int fy = 0; fy < 4; ++fy) {
                    for (int fx = 0; fx < 4; ++fx) {
                        hevc_interp_8tap_qpel_16x16(ref_blk, PADDED_W, fx, fy, pred_hevc, strip_buf);
                        h264_interp_6tap_qpel_16x16(ref_blk, PADDED_W, fx, fy, pred_h264, strip_buf);

                        uint32_t sad1 = sad_16x16_simd(cur_blk, PADDED_W, pred_hevc);
                        uint32_t sad2 = sad_16x16_simd(cur_blk, PADDED_W, pred_h264);

                        if (sad1 < best_hevc_sad) {
                            best_hevc_sad = sad1;
                            best_pos = (fy << 2) | fx;
                        }
                        if (sad2 < best_h264_sad) {
                            best_h264_sad = sad2;
                        }

                        uint64_t bh = XXH64(pred_hevc, sizeof(pred_hevc), (uint64_t)((fy << 2) | fx));
                        uint64_t bh2 = XXH64(pred_h264, sizeof(pred_h264), 0x55aaULL);
                        hash = glorp_fnv1a64_u64(hash, bh ^ bh2);
                    }
                }
                hash = glorp_fnv1a64_u64(hash, (uint64_t)best_pos);
                hash = glorp_fnv1a64_u64(hash, ((uint64_t)best_hevc_sad << 32) | best_h264_sad);
            }
        }
    }

    return hash;
}
