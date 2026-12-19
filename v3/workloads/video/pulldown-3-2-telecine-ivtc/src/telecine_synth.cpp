#include "ivtc.hpp"
#include <math.h>
#include <string.h>

static uint8_t clamp_u8(float v) {
    if (v < 0.0f) return 0;
    if (v > 255.0f) return 255;
    return (uint8_t)(v + 0.5f);
}

void synthesize_film_sequence(uint8_t **film_frames, int num_film) {
    for (int f = 0; f < num_film; f++) {
        uint8_t *dst = film_frames[f];
        float t = (float)f;
        /* Moving high-contrast edges & textured objects so combing is unmistakable */
        float bar_x = 18.0f + t * 3.1f;
        float circ_x = 135.0f - t * 2.6f;
        float circ_y = 60.0f + 22.0f * sinf(t * 0.25f);
        float diag_shift = t * 4.5f;

        for (int y = 0; y < FRAME_H; y++) {
            float fy = (float)y;
            for (int x = 0; x < FRAME_W; x++) {
                float fx = (float)x;
                /* Static subtle studio backdrop */
                float luma = 36.0f + 0.25f * fx + 0.15f * fy;

                /* Moving vertical picket fence (high spatial frequency -> strong combing if mismatched) */
                if (fx >= bar_x && fx < bar_x + 36.0f && y >= 18 && y <= 102) {
                    int stripe = ((int)(fx - bar_x)) & 7;
                    luma = (stripe < 4) ? 228.0f : 32.0f;
                }

                /* Moving diagonal chevron band */
                float dval = sinf((fx + fy - diag_shift) * 0.28f);
                if (y >= 84 && y < 110 && x >= 10 && x < 150) {
                    luma = 128.0f + 85.0f * dval;
                }

                /* Moving circular emblem with thin bright rim */
                float dx = fx - circ_x;
                float dy = fy - circ_y;
                float r2 = dx * dx + dy * dy;
                if (r2 < 256.0f) {
                    luma = (r2 > 169.0f) ? 240.0f : (70.0f + 0.6f * r2);
                }

                dst[y * FRAME_W + x] = clamp_u8(luma);
            }
        }
    }
}

static void copy_top_field(const uint8_t *src_frame, uint8_t *dst_frame) {
    for (int y = 0; y < FRAME_H; y += 2) {
        memcpy(&dst_frame[y * FRAME_W], &src_frame[y * FRAME_W], FRAME_W);
    }
}

static void copy_bot_field(const uint8_t *src_frame, uint8_t *dst_frame) {
    for (int y = 1; y < FRAME_H; y += 2) {
        memcpy(&dst_frame[y * FRAME_W], &src_frame[y * FRAME_W], FRAME_W);
    }
}

int apply_32_telecine_with_splice(uint8_t *const *film_frames, int num_film,
                                  uint8_t **telecine_frames, int splice_at_film_idx) {
    /* Authentic 3:2 telecine pulldown: 4 film frames (A, B, C, D) -> 5 interlaced frames:
       0: (At, Ab), 1: (Bt, Bb), 2: (Bt, Cb), 3: (Ct, Db), 4: (Dt, Db)
       At splice_at_film_idx, simulate a broadcast edit splice dropping one field-cycle
       (shifts cadence phase cleanly to test FSM resynchronization). */
    int out_idx = 0;
    int i = 0;
    while (i + 3 < num_film && out_idx + 5 <= MAX_TELECINE_FRAMES) {
        if (i == splice_at_film_idx) {
            /* Splice: emit single progressive frame and advance 1 film frame to shift cadence */
            copy_top_field(film_frames[i], telecine_frames[out_idx]);
            copy_bot_field(film_frames[i], telecine_frames[out_idx]);
            out_idx++;
            i += 1;
            continue;
        }
        const uint8_t *A = film_frames[i];
        const uint8_t *B = film_frames[i + 1];
        const uint8_t *C = film_frames[i + 2];
        const uint8_t *D = film_frames[i + 3];

        copy_top_field(A, telecine_frames[out_idx]);
        copy_bot_field(A, telecine_frames[out_idx]);
        out_idx++;

        copy_top_field(B, telecine_frames[out_idx]);
        copy_bot_field(B, telecine_frames[out_idx]);
        out_idx++;

        copy_top_field(B, telecine_frames[out_idx]);
        copy_bot_field(C, telecine_frames[out_idx]);
        out_idx++;

        copy_top_field(C, telecine_frames[out_idx]);
        copy_bot_field(D, telecine_frames[out_idx]);
        out_idx++;

        copy_top_field(D, telecine_frames[out_idx]);
        copy_bot_field(D, telecine_frames[out_idx]);
        out_idx++;

        i += 4;
    }
    return out_idx;
}
