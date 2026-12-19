#ifndef PAQ8_H
#define PAQ8_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define PAQ_NUM_INPUTS      16
#define PAQ_NUM_ORDER_CTX   6   /* Order 0, 1, 2, 3, 4, 6 */
#define PAQ_NUM_SPARSE_CTX  3   /* (c2,c4), (c1,c3), nibble-3 */
#define PAQ_CMAP_BUCKETS    16384
#define PAQ_CMAP_MASK       (PAQ_CMAP_BUCKETS - 1)
#define PAQ_CMAP_WAYS       4

#define PAQ_HIST_SIZE       16384
#define PAQ_HIST_MASK       (PAQ_HIST_SIZE - 1)
#define PAQ_MATCH_HASH_SIZE 16384
#define PAQ_MATCH_HASH_MASK (PAQ_MATCH_HASH_SIZE - 1)

#define PAQ_MIXER_CTX_A     64
#define PAQ_MIXER_CTX_B     32
#define PAQ_MIXER_CTX_C     16
#define PAQ_META_CTX        16

#define PAQ_SSE_CTX         64
#define PAQ_SSE_BINS        33

#define PAQ_STRETCH_MIN     (-2047)
#define PAQ_STRETCH_MAX     (2047)

/* Lookup tables initialized once deterministically (src/tables.c) */
typedef struct {
    int16_t stretch[4096];        /* p in [0..4095] -> log-odds [-2047..2047] */
    uint16_t squash[4096];        /* (d + 2048) in [0..4095] -> p in [1..4095] */
    uint8_t state_next[256][2];   /* PAQ8 Markov bit-history transition table */
    uint16_t dt[1024];            /* Adaptive learning rate table (16384 / (n + 2)) */
} PaqTables;

/* Adaptive 8-bit state -> 12-bit probability map */
typedef struct {
    uint32_t t[256]; /* high 22 bits = probability, low 10 bits = update count */
    uint8_t last_state;
} StateMap;

/* 4-way set-associative hash bucket for PAQ8 ContextMap */
typedef struct {
    uint8_t tag[PAQ_CMAP_WAYS];
    uint8_t state[PAQ_CMAP_WAYS];
    uint8_t age[PAQ_CMAP_WAYS];
} CMapBucket;

typedef struct {
    CMapBucket *buckets;
    StateMap sm;
    uint32_t last_bucket;
    uint8_t last_way;
} ContextMap;

/* Longest previous suffix MatchModel */
typedef struct {
    uint32_t *hash_head;
    uint32_t match_pos;
    uint32_t match_len;
    uint32_t expected_byte;
    uint8_t active;
    StateMap sm;
} MatchModel;

/* Autocorrelation periodic RecordModel */
typedef struct {
    uint32_t stride;
    uint32_t stride_hits[8];
    uint32_t last_pos_by_byte[256];
    StateMap sm;
    uint8_t *ctx_states; /* 4096-entry state table */
    uint32_t last_idx;
} RecordModel;

/* ASCII/identifier WordModel */
typedef struct {
    uint32_t word_hash;
    uint32_t prev_word_hash;
    uint32_t word_len;
    uint8_t char_class;
    StateMap sm;
    uint8_t *ctx_states; /* 8192-entry state table */
    uint32_t last_idx;
} WordModel;

/* Run-length & stationary predictor */
typedef struct {
    uint32_t run_len;
    uint8_t run_byte;
    StateMap sm_run;
    StateMap sm_stat;
    uint8_t stat_states[512]; /* indexed by partial byte c0 (1..255) */
    uint16_t last_stat_idx;
} RunStationaryModel;

/* 2-level Indirect context predictor */
typedef struct {
    uint8_t *t1;         /* 4096-entry recent 4-bit state history */
    uint8_t *t2;         /* 4096-entry secondary state table */
    StateMap sm;
    uint32_t last_idx1;
    uint32_t last_idx2;
} IndirectModel;

/* Context-indexed logistic-regression neural mixer bank (16 aligned lanes) */
typedef struct {
    int16_t weights[PAQ_MIXER_CTX_A][PAQ_NUM_INPUTS] __attribute__((aligned(16)));
    int16_t last_pred;
    uint32_t last_ctx;
    uint32_t num_ctx;
} MixerLayer;

typedef struct {
    MixerLayer layer_a; /* (c1_hi, bpos) */
    MixerLayer layer_b; /* (match_bucket, bpos) */
    MixerLayer layer_c; /* (run_bucket, order_class) */
    MixerLayer meta;    /* Second-level meta mixer */
    int16_t last_meta_inputs[PAQ_NUM_INPUTS] __attribute__((aligned(16)));
    int16_t last_meta_d;
    /* Secondary Symbol Estimation (SSE) 2D table */
    uint32_t sse[PAQ_SSE_CTX][PAQ_SSE_BINS]; /* high 22 bits = prob, low 10 bits = count */
    uint32_t last_sse_ctx;
    uint32_t last_sse_bin;
    uint32_t last_sse_frac;
    uint64_t total_simd_dots;
} NeuralMixer;

/* 32-bit PAQ8 Bitwise Arithmetic Coder */
typedef struct {
    uint32_t x1;
    uint32_t x2;
    uint32_t x;       /* current code word (decoder only) */
    uint8_t *buf;
    size_t pos;
    size_t cap;
    bool overflow;
} ArithCoder;

/* Complete PAQ8 Engine Workspace */
typedef struct {
    PaqTables tables;

    /* Shared sliding byte history and partial-byte bit state */
    uint8_t history[PAQ_HIST_SIZE];
    uint32_t pos;       /* total completed bytes */
    uint32_t c0;        /* partial current byte (starts at 1, shifts left with bits) */
    uint32_t c4;        /* last 4 completed bytes: (c4<<8)|c3..c1 */
    uint32_t c8_hi;     /* previous 4 completed bytes: c8..c5 */
    uint32_t bpos;      /* bit position within current byte (0..7) */

    /* 16 heterogeneous bit-level context predictors */
    ContextMap order_maps[PAQ_NUM_ORDER_CTX];
    ContextMap sparse_maps[PAQ_NUM_SPARSE_CTX];
    RunStationaryModel run_stat;
    MatchModel match_mod;
    RecordModel record_mod;
    WordModel word_mod;
    IndirectModel indirect_mod;

    /* Per-bit predictor outputs (aligned for v128 loads) */
    int16_t pred_tx[PAQ_NUM_INPUTS] __attribute__((aligned(16)));
    int8_t  pred_tx8[PAQ_NUM_INPUTS] __attribute__((aligned(16)));

    /* Relaxed-SIMD Neural Logistic Mixer + SSE */
    NeuralMixer mixer;

    /* Arithmetic coder */
    ArithCoder coder;

    /* Telemetry */
    uint64_t total_bits_coded;
    uint64_t total_norm_bytes;
} Paq8Engine;

/* tables.c */
void paq_tables_init(PaqTables *t);
static inline int16_t paq_stretch(const PaqTables *t, uint32_t p) {
    if (p > 4095U) p = 4095U;
    return t->stretch[p];
}
static inline uint16_t paq_squash(const PaqTables *t, int32_t d) {
    if (d < -2048) d = -2048;
    if (d > 2047) d = 2047;
    return t->squash[(uint32_t)(d + 2048)];
}

/* models.c */
bool paq_engine_alloc(Paq8Engine *e);
void paq_engine_reset(Paq8Engine *e);
void paq_models_predict(Paq8Engine *e);
void paq_models_update_bit(Paq8Engine *e, uint32_t y);
void paq_models_finish_byte(Paq8Engine *e, uint8_t byte_val);

/* mixer.c */
void paq_mixer_reset(NeuralMixer *m);
uint32_t paq_mixer_predict(Paq8Engine *e);
void paq_mixer_update(Paq8Engine *e, uint32_t y, uint32_t final_p);

/* arith.c */
void paq_arith_init_encode(ArithCoder *ac, uint8_t *buf, size_t cap);
void paq_arith_init_decode(ArithCoder *ac, uint8_t *buf, size_t len);
void paq_arith_flush(ArithCoder *ac);
size_t paq_compress_block(Paq8Engine *e, const uint8_t *in, size_t in_len, uint8_t *out, size_t out_cap);
bool paq_decompress_block(Paq8Engine *e, uint8_t *comp, size_t comp_len, uint8_t *out, size_t out_len);

#endif /* PAQ8_H */
