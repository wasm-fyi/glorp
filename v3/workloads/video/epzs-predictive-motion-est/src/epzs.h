#ifndef EPZS_H
#define EPZS_H

#include <stdint.h>
#include <stddef.h>

#define FRAME_W 128
#define FRAME_H 128
#define MB_SIZE 16
#define MB_COLS (FRAME_W / MB_SIZE)
#define MB_ROWS (FRAME_H / MB_SIZE)
#define NUM_MBS (MB_COLS * MB_ROWS)
#define SEARCH_RANGE 16
#define PAD 20
#define PADDED_STRIDE (FRAME_W + 2 * PAD)
#define PADDED_HEIGHT (FRAME_H + 2 * PAD)
#define PADDED_BYTES (PADDED_STRIDE * PADDED_HEIGHT)

typedef struct {
    int16_t dx;       /* integer-pel x offset */
    int16_t dy;       /* integer-pel y offset */
    int16_t qdx;      /* quarter-pel x offset (4 * dx + sub) */
    int16_t qdy;      /* quarter-pel y offset (4 * dy + sub) */
    uint32_t best_sad;
    uint32_t best_satd;
    uint32_t evals;
} EpzsResult;

/* Relaxed-SIMD SAD & Hadamard SATD kernels */
uint32_t sad16x16_relaxed(const uint8_t *cur, int cur_stride, const uint8_t *ref, int ref_stride);
uint32_t satd16x16_qpel_relaxed(
    const uint8_t *cur, int cur_stride,
    const uint8_t *ref_base, int ref_stride,
    int qdx, int qdy);

/* EPZS motion estimation pass */
void epzs_estimate_frame(
    const uint8_t *cur_padded,
    const uint8_t *ref_padded,
    const EpzsResult *prev_mvs,
    const EpzsResult *prev2_mvs,
    EpzsResult *out_mvs,
    int has_prev,
    int has_prev2);

/* Multi-memory (memory64) archive helpers from epzs_mm.wat */
void epzs_mm_reset(void);
void epzs_mm_store_ref(uint64_t slot, const uint8_t *src, uint32_t nbytes);
void epzs_mm_load_ref(uint64_t slot, uint8_t *dst, uint32_t nbytes);
void epzs_mm_store_mvs(uint64_t slot, const EpzsResult *mvs, uint32_t count);
uint64_t epzs_mm_hash_mvs(uint64_t slot, uint32_t count, uint64_t seed);

#endif
