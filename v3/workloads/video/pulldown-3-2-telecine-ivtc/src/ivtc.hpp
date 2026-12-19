#ifndef IVTC_HPP
#define IVTC_HPP

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

static constexpr int FRAME_W = 160;
static constexpr int FRAME_H = 120;
static constexpr int FIELD_H = FRAME_H / 2;
static constexpr int FRAME_BYTES = FRAME_W * FRAME_H;
static constexpr int FIELD_BYTES = FRAME_W * FIELD_H;
static constexpr int NUM_FILM_FRAMES = 40;
static constexpr int MAX_TELECINE_FRAMES = 64;

struct FieldMetrics {
    uint32_t comb_curr;       /* combing score for (curr_top, curr_bot) */
    uint32_t comb_prev_top;   /* combing score for (prev_top, curr_bot) */
    uint32_t comb_prev_bot;   /* combing score for (curr_top, prev_bot) */
    uint32_t top_sad;         /* SAD(curr_top, prev_top) */
    uint32_t bot_sad;         /* SAD(curr_bot, prev_bot) */
};

enum class MatchMode : int32_t {
    CURR_CURR = 0,  /* progressive frame from current top & current bottom */
    PREV_TOP  = 1,  /* match current bottom with previous top */
    PREV_BOT  = 2,  /* match current top with previous bottom */
    DEINTERLACE = 3 /* fallback edge-adaptive deinterlace on cadence splice */
};

struct CadenceDecision {
    bool emit_frame;
    MatchMode mode;
    int32_t phase;
    bool locked;
};

struct CadenceFSM {
    int32_t phase;
    int32_t lock_conf;
    bool locked;
    uint32_t locks_acquired;
    uint32_t splice_resets;
    uint32_t dropped_dups;
    uint32_t deinterlaced_fallbacks;
    FieldMetrics history[5];
    int32_t hist_count;
};

extern "C" {
void ivtc_mm_reset(void);
void ivtc_ring_push_fields(int32_t slot, const uint8_t *top_ptr, const uint8_t *bot_ptr);
void ivtc_ring_load_fields(int32_t slot, uint8_t *top_dst, uint8_t *bot_dst);
void ivtc_log_metric(int32_t idx, int32_t comb, int32_t top_sad, int32_t bot_sad, int32_t phase);
int32_t ivtc_frames_pushed(void);
}

/* telecine_synth.cpp */
void synthesize_film_sequence(uint8_t **film_frames, int num_film);
int apply_32_telecine_with_splice(uint8_t *const *film_frames, int num_film,
                                  uint8_t **telecine_frames, int splice_at_film_idx);

/* field_metrics.cpp */
void split_fields(const uint8_t *frame, uint8_t *top_out, uint8_t *bot_out);
void merge_fields(const uint8_t *top_in, const uint8_t *bot_in, uint8_t *frame_out);
void deinterlace_field(const uint8_t *top_in, uint8_t *frame_out);
uint32_t compute_combing_simd(const uint8_t *top_f, const uint8_t *bot_f);
uint32_t compute_field_sad_simd(const uint8_t *f1, const uint8_t *f2);
FieldMetrics analyze_field_pair(const uint8_t *curr_top, const uint8_t *curr_bot,
                                const uint8_t *prev_top, const uint8_t *prev_bot);

/* cadence_fsm.cpp */
void fsm_init(CadenceFSM *fsm);
CadenceDecision fsm_step(CadenceFSM *fsm, int frame_idx, const FieldMetrics &m);

#endif /* IVTC_HPP */
