#include "jxl_modular.h"
#include <wasm_simd128.h>

/* ============================================================================
 * JPEG XL Hybrid-Uint Tokenization (ISO/IEC 18181-1, split_exp=4, msb=2, lsb=0)
 * ============================================================================ */
HybridToken jxl_hybrid_uint_encode(int32_t signed_res) {
    uint32_t u = (signed_res >= 0)
        ? ((uint32_t)signed_res << 1)
        : (((uint32_t)(-(signed_res + 1)) << 1) | 1u);

    HybridToken ht;
    if (__builtin_expect(u < 16u, 1)) {
        ht.token = (uint8_t)u;
        ht.nbits = 0;
        ht.extra = 0;
        return ht;
    }
    uint32_t n = 31u - (uint32_t)__builtin_clz(u); /* floor(log2(u)) >= 4 */
    uint32_t nbits = n - 2u;                       /* keep 2 MSB bits after leading 1 in token */
    uint32_t msb2 = (u >> nbits) & 3u;             /* 0..3 */
    uint32_t tok = 16u + ((n - 4u) << 2) + msb2;
    if (__builtin_expect(tok >= JXL_MAX_TOKENS, 0)) tok = JXL_MAX_TOKENS - 1;
    ht.token = (uint8_t)tok;
    ht.nbits = (uint8_t)nbits;
    ht.extra = u & ((1u << nbits) - 1u);
    return ht;
}

int32_t jxl_hybrid_uint_decode(uint8_t token, uint8_t nbits, uint32_t extra) {
    uint32_t u;
    if (__builtin_expect(token < 16u, 1)) {
        u = (uint32_t)token;
    } else {
        uint32_t t = (uint32_t)token - 16u;
        uint32_t n = (t >> 2) + 4u;
        uint32_t msb2 = t & 3u;
        u = ((4u | msb2) << (n - 2u)) | extra;
        (void)nbits;
    }
    return (u & 1u) ? -((int32_t)(u >> 1) + 1) : (int32_t)(u >> 1);
}

/* ============================================================================
 * 12-bit rANS Histogram Normalization & O(1) Vose Alias Table Construction
 * ============================================================================ */
static void normalize_histogram(const uint32_t raw_counts[JXL_MAX_TOKENS], RansContext *rc) {
    uint64_t total = 0;
    int32_t nz_count = 0;
    for (int s = 0; s < JXL_MAX_TOKENS; s++) {
        total += raw_counts[s];
        if (raw_counts[s] > 0) nz_count++;
    }
    if (total == 0) {
        for (int s = 0; s < JXL_MAX_TOKENS; s++) rc->freq[s] = 0;
        rc->freq[0] = RANS_M;
        rc->cum_freq[0] = 0;
        for (int s = 1; s < JXL_MAX_TOKENS; s++) rc->cum_freq[s] = RANS_M;
        return;
    }

    int32_t assigned = 0;
    int32_t max_sym = 0;
    uint32_t max_raw = 0;
    for (int s = 0; s < JXL_MAX_TOKENS; s++) {
        if (raw_counts[s] == 0) {
            rc->freq[s] = 0;
        } else {
            uint32_t f = (uint32_t)(((uint64_t)raw_counts[s] * (uint64_t)RANS_M + (total >> 1)) / total);
            if (f < 1u) f = 1u;
            rc->freq[s] = (uint16_t)f;
            assigned += (int32_t)f;
            if (raw_counts[s] > max_raw) {
                max_raw = raw_counts[s];
                max_sym = s;
            }
        }
    }

    /* Adjust frequencies to sum to EXACTLY RANS_M (4096) while preserving freq >= 1 */
    int32_t diff = (int32_t)RANS_M - assigned;
    if (diff > 0) {
        rc->freq[max_sym] = (uint16_t)(rc->freq[max_sym] + diff);
    } else if (diff < 0) {
        int32_t excess = -diff;
        while (excess > 0) {
            int32_t best_s = -1;
            uint16_t best_f = 1;
            for (int s = 0; s < JXL_MAX_TOKENS; s++) {
                if (rc->freq[s] > best_f) {
                    best_f = rc->freq[s];
                    best_s = s;
                }
            }
            if (best_s < 0) break;
            int32_t take = (int32_t)rc->freq[best_s] - 1;
            if (take > excess) take = excess;
            rc->freq[best_s] = (uint16_t)(rc->freq[best_s] - take);
            excess -= take;
        }
    }
    (void)nz_count;

    uint16_t cum = 0;
    for (int s = 0; s < JXL_MAX_TOKENS; s++) {
        rc->cum_freq[s] = cum;
        cum = (uint16_t)(cum + rc->freq[s]);
    }
}

/*
 * Build authentic JPEG XL O(1) Vose Alias Table for rANS decoding (64 buckets x 64 = 4096).
 * Every bucket b in [0..63] stores at most 2 symbols (sym_lo[b], sym_hi[b]), cutoff[b],
 * and exact symbol-relative offsets (off_lo[b], off_hi[b]) so rANS decode needs ZERO search!
 *
 * Also builds an exact slot->(bucket_pos) mapping for the encoder's cumulative offsets
 * so encoder and alias-table decoder match bijectively!
 */
static void rans_build_alias_table(RansContext *rc, uint16_t enc_slot_start[JXL_MAX_TOKENS]) {
    /*
     * JPEG XL Alias rANS bijection:
     * Partition M=4096 into 64 buckets of size S=64.
     * Assign each symbol s with frequency f_s into buckets:
     *   - Underfull symbols (rem < 64) sit at the start of a bucket [0 .. rem-1]
     *   - Overfull symbols (rem >= 64) fill the tail [cutoff .. 63] of underfull buckets,
     *     and consume full buckets of 64 until their remainder < 64!
     * Track each symbol's running offset inside its frequency interval [0 .. f_s - 1].
     * Store direct mapping in enc_pos[s][k] -> Wait: even cleaner & standard in libjxl:
     * For each symbol s, libjxl stores a small per-symbol alias remap or builds the exact
     * bijection where each bucket maps contiguous slices of [0..f_s-1] -> slot [0..4095].
     */
    int32_t rem[JXL_MAX_TOKENS];
    uint16_t sym_off[JXL_MAX_TOKENS];
    int32_t under[JXL_MAX_TOKENS], over[JXL_MAX_TOKENS];
    int32_t n_under = 0, n_over = 0;

    for (int s = 0; s < JXL_MAX_TOKENS; s++) {
        rem[s] = (int32_t)rc->freq[s];
        sym_off[s] = 0;
        if (rem[s] == 0) continue;
        if (rem[s] < RANS_BUCKET_SIZE) under[n_under++] = s;
        else over[n_over++] = s;
    }

    int32_t b = 0;
    while (b < RANS_BUCKETS) {
        if (n_under > 0 && n_over > 0) {
            int32_t u = under[--n_under];
            int32_t o = over[n_over - 1];
            int32_t cut = rem[u];
            int32_t fill = RANS_BUCKET_SIZE - cut;

            rc->sym_lo[b]  = (uint8_t)u;
            rc->sym_hi[b]  = (uint8_t)o;
            rc->cutoff[b]  = (uint8_t)cut;
            rc->off_lo[b]  = sym_off[u];
            rc->off_hi[b]  = sym_off[o];
            rc->freq_lo[b] = rc->freq[u];
            rc->freq_hi[b] = rc->freq[o];

            sym_off[u] = (uint16_t)(sym_off[u] + cut);
            sym_off[o] = (uint16_t)(sym_off[o] + fill);
            rem[u] = 0;
            rem[o] -= fill;
            if (rem[o] < RANS_BUCKET_SIZE) {
                n_over--;
                if (rem[o] > 0) under[n_under++] = o;
            }
            b++;
        } else if (n_over > 0) {
            int32_t o = over[n_over - 1];
            rc->sym_lo[b]  = (uint8_t)o;
            rc->sym_hi[b]  = (uint8_t)o;
            rc->cutoff[b]  = RANS_BUCKET_SIZE;
            rc->off_lo[b]  = sym_off[o];
            rc->off_hi[b]  = sym_off[o];
            rc->freq_lo[b] = rc->freq[o];
            rc->freq_hi[b] = rc->freq[o];

            sym_off[o] = (uint16_t)(sym_off[o] + RANS_BUCKET_SIZE);
            rem[o] -= RANS_BUCKET_SIZE;
            if (rem[o] < RANS_BUCKET_SIZE) {
                n_over--;
                if (rem[o] > 0) under[n_under++] = o;
            }
            b++;
        } else if (n_under > 0) {
            int32_t u = under[--n_under];
            rc->sym_lo[b]  = (uint8_t)u;
            rc->sym_hi[b]  = (uint8_t)u;
            rc->cutoff[b]  = RANS_BUCKET_SIZE;
            rc->off_lo[b]  = sym_off[u];
            rc->off_hi[b]  = sym_off[u];
            rc->freq_lo[b] = rc->freq[u];
            rc->freq_hi[b] = rc->freq[u];
            b++;
        } else {
            break;
        }
    }
    (void)enc_slot_start;
}

/*
 * Build inverse lookup table for the encoder: given (symbol s, local_pos k in 0..freq[s]-1),
 * return exact slot in [0..4095] whose alias bucket decodes back to (s, k)!
 * Total size: 4096 * uint16_t = 8 KiB per context (fast, exact O(1) during rANS encoding).
 */
static void rans_build_enc_remap(const RansContext *rc, uint16_t remap[RANS_M]) {
    for (int32_t b = 0; b < RANS_BUCKETS; b++) {
        uint8_t cut = rc->cutoff[b];
        uint8_t slo = rc->sym_lo[b];
        uint8_t shi = rc->sym_hi[b];
        uint16_t olo = rc->off_lo[b];
        uint16_t ohi = rc->off_hi[b];
        for (int32_t r = 0; r < RANS_BUCKET_SIZE; r++) {
            uint16_t slot = (uint16_t)((b << RANS_BUCKET_SHIFT) + r);
            if (r < (int32_t)cut) {
                remap[rc->cum_freq[slo] + olo + (uint16_t)r] = slot;
            } else {
                remap[rc->cum_freq[shi] + ohi + (uint16_t)(r - (int32_t)cut)] = slot;
            }
        }
    }
}

/* ============================================================================
 * Vectorized Token-Class Analytics (Wasm 3.0 Relaxed SIMD)
 * ============================================================================ */
static uint32_t analyze_tokens_relaxed_simd(const CodedSym *syms, size_t count) {
    /* 16-entry class LUT mapping (token & 15) -> complexity weight in [1..120] */
    const v128_t cls_lut = wasm_i8x16_const(1, 2, 3, 5, 8, 12, 17, 23, 30, 38, 47, 57, 68, 80, 93, 107);
    const v128_t mask0f  = wasm_i8x16_splat(0x0F);
    const v128_t ctx_wt  = wasm_i8x16_const(3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59);
    v128_t acc = wasm_i32x4_splat(0);

    uint8_t tbuf[16];
    for (size_t i = 0; i + 16 <= count; i += 16) {
        for (int k = 0; k < 16; k++) {
            tbuf[k] = (uint8_t)((syms[i + (size_t)k].token ^ syms[i + (size_t)k].ctx) & 0x0F);
        }
        v128_t idx = wasm_v128_and(wasm_v128_load(tbuf), mask0f);
        v128_t mapped = wasm_i8x16_relaxed_swizzle(cls_lut, idx);
        /* ctx_wt lanes strictly in [3, 59] <= 127 (deterministic i7x16 domain) */
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(mapped, ctx_wt, acc);
    }
    int32_t lanes[4];
    wasm_v128_store(lanes, acc);
    return (uint32_t)(lanes[0] + lanes[1] * 3 + lanes[2] * 7 + lanes[3] * 13);
}

/* ============================================================================
 * rANS + Alias Table Encoder & Decoder
 * ============================================================================ */
void jxl_rans_encode(const CodedSym *syms, size_t count, int32_t num_ctxs, JxlBitstream *bs) {
    bs->num_symbols = count;
    bs->num_ctxs = num_ctxs;
    bs->simd_analytics = analyze_tokens_relaxed_simd(syms, count);

    /* 1. Accumulate empirical histograms per MA context */
    uint32_t counts[JXL_MAX_CONTEXTS][JXL_MAX_TOKENS];
    for (int c = 0; c < num_ctxs; c++) {
        for (int s = 0; s < JXL_MAX_TOKENS; s++) counts[c][s] = 0;
    }
    for (size_t i = 0; i < count; i++) {
        counts[syms[i].ctx][syms[i].token]++;
    }

    /* 2. Normalize histograms to M=4096, build Vose Alias Tables + encoder remaps */
    uint16_t *enc_remaps = (uint16_t *)glorp_malloc((size_t)num_ctxs * RANS_M * sizeof(uint16_t));
    for (int c = 0; c < num_ctxs; c++) {
        normalize_histogram(counts[c], &bs->ctxs[c]);
        rans_build_alias_table(&bs->ctxs[c], NULL);
        rans_build_enc_remap(&bs->ctxs[c], &enc_remaps[(size_t)c * RANS_M]);
    }

    /* 3. Pack Hybrid-Uint extra bits forward into raw_bits buffer */
    size_t max_raw_bytes = count * 2 + 16;
    bs->raw_bits = (uint8_t *)glorp_malloc(max_raw_bytes);
    size_t raw_pos = 0;
    uint64_t bit_buf = 0;
    int bit_cnt = 0;
    for (size_t i = 0; i < count; i++) {
        uint8_t nb = syms[i].nbits;
        if (__builtin_expect(nb > 0, 0)) {
            bit_buf |= ((uint64_t)syms[i].extra) << bit_cnt;
            bit_cnt += (int)nb;
            while (bit_cnt >= 8) {
                bs->raw_bits[raw_pos++] = (uint8_t)(bit_buf & 0xFFu);
                bit_buf >>= 8;
                bit_cnt -= 8;
            }
        }
    }
    if (bit_cnt > 0) bs->raw_bits[raw_pos++] = (uint8_t)(bit_buf & 0xFFu);
    bs->raw_byte_len = raw_pos;

    /* 4. Backward 12-bit rANS encoding using alias-bijective slots */
    size_t max_words = count + 64;
    uint16_t *rev_words = (uint16_t *)glorp_malloc(max_words * sizeof(uint16_t));
    size_t wpos = 0;
    uint32_t state = RANS_L;

    for (size_t i = count; i > 0; i--) {
        const CodedSym *cs = &syms[i - 1];
        const RansContext *rc = &bs->ctxs[cs->ctx];
        uint32_t freq = rc->freq[cs->token];
        uint64_t max_state = ((uint64_t)(RANS_L >> RANS_LOG_M) << 16) * (uint64_t)freq;
        if (__builtin_expect((uint64_t)state >= max_state, 0)) {
            rev_words[wpos++] = (uint16_t)(state & 0xFFFFu);
            state >>= 16;
        }
        uint32_t q = state / freq;
        uint32_t r = state - q * freq;
        uint16_t alias_slot = enc_remaps[(size_t)cs->ctx * RANS_M + rc->cum_freq[cs->token] + r];
        state = (q << RANS_LOG_M) + (uint32_t)alias_slot;
    }

    bs->rans_final_state = state;
    bs->rans_word_len = wpos;
    bs->rans_words = (uint16_t *)glorp_malloc((wpos + 4) * sizeof(uint16_t));
    /* Reverse emitted 16-bit words into forward decode order */
    for (size_t i = 0; i < wpos; i++) {
        bs->rans_words[i] = rev_words[wpos - 1 - i];
    }
}

void jxl_rans_decode(const JxlBitstream *bs, CodedSym *out_syms) {
    uint32_t state = bs->rans_final_state;
    size_t wpos = 0;
    size_t raw_pos = 0;
    uint64_t bit_buf = 0;
    int bit_cnt = 0;

    for (size_t i = 0; i < bs->num_symbols; i++) {
        /* Note: caller pre-populates ctx when streaming, or we decode token using out_syms[i].ctx */
        uint8_t ctx = out_syms[i].ctx;
        const RansContext *rc = &bs->ctxs[ctx];

        /* O(1) Vose Alias Table rANS symbol decode (ZERO binary search!) */
        uint32_t slot = state & (RANS_M - 1u);
        uint32_t b    = slot >> RANS_BUCKET_SHIFT;
        uint32_t rem  = slot & RANS_BUCKET_MASK;
        uint32_t cut  = rc->cutoff[b];

        uint8_t sym;
        uint32_t freq, local_r;
        if (rem < cut) {
            sym     = rc->sym_lo[b];
            freq    = rc->freq_lo[b];
            local_r = (uint32_t)rc->off_lo[b] + rem;
        } else {
            sym     = rc->sym_hi[b];
            freq    = rc->freq_hi[b];
            local_r = (uint32_t)rc->off_hi[b] + (rem - cut);
        }

        state = freq * (state >> RANS_LOG_M) + local_r;
        if (__builtin_expect(state < RANS_L && wpos < bs->rans_word_len, 0)) {
            state = (state << 16) | (uint32_t)bs->rans_words[wpos++];
        }

        uint8_t nb = (sym < 16u) ? 0u : (uint8_t)(((sym - 16u) >> 2) + 2u);
        uint32_t extra = 0;
        if (__builtin_expect(nb > 0, 0)) {
            while (bit_cnt < (int)nb) {
                uint8_t byte = (raw_pos < bs->raw_byte_len) ? bs->raw_bits[raw_pos++] : 0u;
                bit_buf |= ((uint64_t)byte) << bit_cnt;
                bit_cnt += 8;
            }
            extra = (uint32_t)(bit_buf & ((1ULL << nb) - 1ULL));
            bit_buf >>= nb;
            bit_cnt -= (int)nb;
        }

        out_syms[i].token = sym;
        out_syms[i].nbits = nb;
        out_syms[i].extra = extra;
    }
}
