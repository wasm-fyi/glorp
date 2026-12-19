#include "ivtc.hpp"
#include "xxhash.h"
#include <string.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    ivtc_mm_reset();

    uint8_t *film_frames[NUM_FILM_FRAMES];
    for (int i = 0; i < NUM_FILM_FRAMES; i++) {
        film_frames[i] = (uint8_t *)glorp_malloc(FRAME_BYTES);
    }

    uint8_t *telecine_frames[MAX_TELECINE_FRAMES];
    uint8_t *recovered_frames[MAX_TELECINE_FRAMES];
    for (int i = 0; i < MAX_TELECINE_FRAMES; i++) {
        telecine_frames[i] = (uint8_t *)glorp_malloc(FRAME_BYTES);
        recovered_frames[i] = (uint8_t *)glorp_malloc(FRAME_BYTES);
    }

    synthesize_film_sequence(film_frames, NUM_FILM_FRAMES);
    int n_telecine = apply_32_telecine_with_splice(film_frames, NUM_FILM_FRAMES,
                                                   telecine_frames, 20);

    uint8_t *curr_top = (uint8_t *)glorp_malloc(FIELD_BYTES);
    uint8_t *curr_bot = (uint8_t *)glorp_malloc(FIELD_BYTES);
    uint8_t *prev_top = (uint8_t *)glorp_malloc(FIELD_BYTES);
    uint8_t *prev_bot = (uint8_t *)glorp_malloc(FIELD_BYTES);
    memset(prev_top, 0, FIELD_BYTES);
    memset(prev_bot, 0, FIELD_BYTES);

    uint8_t *rt = (uint8_t *)glorp_malloc(FIELD_BYTES);
    uint8_t *rb = (uint8_t *)glorp_malloc(FIELD_BYTES);

    CadenceFSM fsm;
    fsm_init(&fsm);

    int n_recovered = 0;
    uint64_t telecine_comb_sum = 0;
    uint64_t recovered_comb_sum = 0;
    uint64_t digest = glorp_fnv1a64_init();

    for (int i = 0; i < n_telecine; i++) {
        split_fields(telecine_frames[i], curr_top, curr_bot);
        int slot = i % 5;
        ivtc_ring_push_fields(slot, curr_top, curr_bot);

        FieldMetrics m = analyze_field_pair(curr_top, curr_bot, prev_top, prev_bot);
        telecine_comb_sum += m.comb_curr;

        CadenceDecision dec = fsm_step(&fsm, i, m);
        ivtc_log_metric(i, (int32_t)m.comb_curr, (int32_t)m.top_sad, (int32_t)m.bot_sad, dec.phase);

        if (dec.emit_frame) {
            uint8_t *out = recovered_frames[n_recovered];
            switch (dec.mode) {
                case MatchMode::CURR_CURR:
                    merge_fields(curr_top, curr_bot, out);
                    break;
                case MatchMode::PREV_TOP:
                    merge_fields(prev_top, curr_bot, out);
                    break;
                case MatchMode::PREV_BOT:
                    merge_fields(curr_top, prev_bot, out);
                    break;
                case MatchMode::DEINTERLACE:
                    deinterlace_field(curr_top, out);
                    break;
            }
            /* Measure residual combing on recovered progressive frame */
            split_fields(out, rt, rb);
            recovered_comb_sum += compute_combing_simd(rt, rb);

            uint64_t fh = XXH64(out, FRAME_BYTES, 0x49565443ULL + (uint64_t)n_recovered);
            digest = glorp_fnv1a64_u64(digest, fh);
            n_recovered++;
        }

        int prev_slot = i % 5;
        ivtc_ring_load_fields(prev_slot, prev_top, prev_bot);
    }

    digest = glorp_fnv1a64_u64(digest, (uint64_t)n_telecine);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)n_recovered);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)fsm.locks_acquired);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)fsm.splice_resets);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)fsm.dropped_dups);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)fsm.deinterlaced_fallbacks);
    digest = glorp_fnv1a64_u64(digest, telecine_comb_sum);
    digest = glorp_fnv1a64_u64(digest, recovered_comb_sum);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)ivtc_frames_pushed());
    return digest;
}
