#include "paq8.h"

/*
 * Exact pure-integer sigmoid squash(d) = 4096 / (1 + exp(-d / 256))
 * computed via deterministic piecewise-exact 64-bit Padé / binary exponentiation
 * so there is ZERO platform/libm floating-point variance across V8 and Wasmtime.
 */

/* Precomputed exp(-k / 256) * 2^30 for k = 0..15? Even simpler:
 * exp(-x) for x >= 0 via range reduction x = n * ln(2) + r where |r| <= ln(2)/2,
 * using 64-bit Q32 integer Taylor polynomial for exp(-r)!
 * Q32: 1.0 = (1ULL << 32).
 */
static uint64_t exp_neg_q32(uint32_t d_abs) {
    /* Input represents x = d_abs / 256.0, d_abs in [0..2048] (x in [0..8.0]). */
    /* ln(2) in Q32 = 2977044472ULL */
    const uint64_t LN2_Q32 = 2977044472ULL;
    uint64_t x_q32 = ((uint64_t)d_abs) << 24; /* d_abs / 256 in Q32 */

    uint32_t n = (uint32_t)(x_q32 / LN2_Q32);
    uint64_t r = x_q32 - (uint64_t)n * LN2_Q32; /* 0 <= r < ln(2) in Q32 */

    /* Evaluate exp(-r) = 1 - r + r^2/2 - r^3/6 + r^4/24 - r^5/120 + r^6/720 - r^7/5040 + r^8/40320 */
    const uint64_t ONE = 1ULL << 32;
    uint64_t r2 = (r * r) >> 32;
    uint64_t r3 = (r2 * r) >> 32;
    uint64_t r4 = (r3 * r) >> 32;
    uint64_t r5 = (r4 * r) >> 32;
    uint64_t r6 = (r5 * r) >> 32;
    uint64_t r7 = (r6 * r) >> 32;
    uint64_t r8 = (r7 * r) >> 32;

    uint64_t pos = ONE + (r2 / 2ULL) + (r4 / 24ULL) + (r6 / 720ULL) + (r8 / 40320ULL);
    uint64_t neg = r + (r3 / 6ULL) + (r5 / 120ULL) + (r7 / 5040ULL);
    uint64_t e_r = (pos > neg) ? (pos - neg) : 1ULL;

    if (n >= 32U) return 1ULL;
    uint64_t res = e_r >> n;
    return res ? res : 1ULL;
}

static void init_squash_stretch(PaqTables *t) {
    const uint64_t ONE = 1ULL << 32;

    /* Compute strictly symmetric squash(d) for d in [-2048..2047] */
    for (int32_t d = 0; d < 2048; d++) {
        uint64_t em = exp_neg_q32((uint32_t)d); /* exp(-d/256) in Q32 */
        /* p = 4096 / (1 + em) = (4096 * ONE) / (ONE + em) */
        uint64_t denom = ONE + em;
        uint32_t p = (uint32_t)(((4096ULL * ONE) + (denom >> 1)) / denom);
        if (p < 1U) p = 1U;
        if (p > 4095U) p = 4095U;
        t->squash[(uint32_t)(d + 2048)] = (uint16_t)p;

        if (d > 0) {
            uint32_t pm = 4096U - p;
            if (pm < 1U) pm = 1U;
            if (pm > 4095U) pm = 4095U;
            t->squash[(uint32_t)(2048 - d)] = (uint16_t)pm;
        }
    }
    t->squash[0] = 1U;

    /* Invert squash to build stretch[0..4095] */
    int32_t pi = 0;
    for (int32_t x = -2047; x <= 2047; x++) {
        int32_t i = (int32_t)t->squash[(uint32_t)(x + 2048)];
        while (pi <= i && pi < 4096) {
            t->stretch[pi] = (int16_t)x;
            pi++;
        }
    }
    while (pi < 4096) {
        t->stretch[pi] = 2047;
        pi++;
    }
    t->stretch[0] = -2047;
}

/*
 * Build PAQ8 256-state bit-history Markov automaton:
 * Each state encodes a pair (n0, n1) of observed 0-bits and 1-bits plus recency.
 * States 0..255 cover exact small pairs (n0, n1) up to total count ~15, plus
 * long-run states and asymmetric decay states when a rare opposite bit arrives.
 */
static void init_state_table(PaqTables *t) {
    /* Construct deterministic bijection between state index and (n0, n1) counts */
    uint8_t n0_of[256];
    uint8_t n1_of[256];
    uint8_t map[20][20];
    for (int a = 0; a < 20; a++) {
        for (int b = 0; b < 20; b++) {
            map[a][b] = 255;
        }
    }

    int idx = 0;
    /* Enumerate (n0, n1) in increasing total count order so low counts get exact states */
    for (int sum = 0; sum <= 18 && idx < 220; sum++) {
        for (int n0 = 0; n0 <= sum && idx < 220; n0++) {
            int n1 = sum - n0;
            if (n0 < 20 && n1 < 20) {
                n0_of[idx] = (uint8_t)n0;
                n1_of[idx] = (uint8_t)n1;
                map[n0][n1] = (uint8_t)idx;
                idx++;
            }
        }
    }
    /* Remaining 36 states: pure long-run 0s (18 states) and pure long-run 1s (18 states) */
    int run0_base = idx;
    for (int k = 0; k < 18 && idx < 256; k++) {
        n0_of[idx] = (uint8_t)(20 + k * 4);
        n1_of[idx] = 0;
        idx++;
    }
    int run1_base = idx;
    for (int k = 0; idx < 256; k++) {
        n0_of[idx] = 0;
        n1_of[idx] = (uint8_t)(20 + k * 4);
        idx++;
    }

    for (int s = 0; s < 256; s++) {
        for (int y = 0; y <= 1; y++) {
            int n0 = n0_of[s];
            int n1 = n1_of[s];

            if (s >= run0_base && s < run1_base) {
                if (y == 0) {
                    int next_s = (s + 1 < run1_base) ? (s + 1) : s;
                    t->state_next[s][0] = (uint8_t)next_s;
                } else {
                    /* Contradictory 1 after long 0-run: halve 0-count with recency bias */
                    int h0 = (n0 >> 3) + 2;
                    if (h0 > 14) h0 = 14;
                    t->state_next[s][1] = map[h0][1];
                }
                continue;
            }
            if (s >= run1_base) {
                if (y == 1) {
                    int next_s = (s + 1 < 256) ? (s + 1) : s;
                    t->state_next[s][1] = (uint8_t)next_s;
                } else {
                    int h1 = (n1 >> 3) + 2;
                    if (h1 > 14) h1 = 14;
                    t->state_next[s][0] = map[1][h1];
                }
                continue;
            }

            if (y == 0) {
                n0++;
                if (n1 > 2) n1 = (n1 >> 1) + 1; /* PAQ8 non-stationary recency decay */
            } else {
                n1++;
                if (n0 > 2) n0 = (n0 >> 1) + 1;
            }

            if (n1 == 0 && n0 >= 19) {
                t->state_next[s][y] = (uint8_t)run0_base;
            } else if (n0 == 0 && n1 >= 19) {
                t->state_next[s][y] = (uint8_t)run1_base;
            } else {
                while (n0 + n1 > 18 || n0 >= 20 || n1 >= 20 || map[n0][n1] == 255) {
                    n0 = (n0 + 1) >> 1;
                    n1 = (n1 + 1) >> 1;
                }
                t->state_next[s][y] = map[n0][n1];
            }
        }
    }
}

void paq_tables_init(PaqTables *t) {
    init_squash_stretch(t);
    init_state_table(t);
    for (uint32_t i = 0; i < 1024U; i++) {
        t->dt[i] = (uint16_t)(16384U / (i + i + 3U));
    }
}
