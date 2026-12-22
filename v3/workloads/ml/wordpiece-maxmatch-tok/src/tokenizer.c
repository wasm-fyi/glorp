#include "wp.h"
#include <wasm_simd128.h>

static inline bool is_ascii_punct(uint8_t c) {
    return (c >= 33 && c <= 47) || (c >= 58 && c <= 64) ||
           (c >= 91 && c <= 96) || (c >= 123 && c <= 126);
}

static inline bool is_ascii_space(uint8_t c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

/// Normalize text: ASCII uppercase -> lowercase in 16-byte chunks using
/// Wasm 3.0 relaxed-simd laneselect, and isolate punctuation with spaces.
size_t wp_normalize_text_simd(const char *src, size_t len, char *dst, size_t cap) {
    char lowered[4096];
    if (len > sizeof(lowered)) len = sizeof(lowered);

    const v128_t v_A = wasm_i8x16_splat('A' - 1);
    const v128_t v_Z = wasm_i8x16_splat('Z' + 1);
    const v128_t v_diff = wasm_i8x16_splat(32);

    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t chunk = wasm_v128_load(src + i);
        v128_t gt_a = wasm_i8x16_gt(chunk, v_A);
        v128_t lt_z = wasm_i8x16_lt(chunk, v_Z);
        v128_t is_upper = wasm_v128_and(gt_a, lt_z);
        v128_t lower = wasm_i8x16_add(chunk, v_diff);
        v128_t out = wasm_i8x16_relaxed_laneselect(lower, chunk, is_upper);
        wasm_v128_store(lowered + i, out);
    }
    for (; i < len; i++) {
        uint8_t c = (uint8_t)src[i];
        lowered[i] = (c >= 'A' && c <= 'Z') ? (char)(c + 32) : (char)c;
    }

    size_t out_n = 0;
    bool prev_space = true;
    for (size_t j = 0; j < len && out_n + 4 < cap; j++) {
        uint8_t c = (uint8_t)lowered[j];
        if (c == 0 || c == 0x7f) continue;
        if (is_ascii_space(c)) {
            if (!prev_space) {
                dst[out_n++] = ' ';
                prev_space = true;
            }
        } else if (is_ascii_punct(c)) {
            if (!prev_space) {
                dst[out_n++] = ' ';
            }
            dst[out_n++] = (char)c;
            dst[out_n++] = ' ';
            prev_space = true;
        } else {
            dst[out_n++] = (char)c;
            prev_space = false;
        }
    }
    if (out_n > 0 && dst[out_n - 1] == ' ') {
        out_n--;
    }
    return out_n;
}

/// Tail-recursive WordPiece longest-prefix matcher for a single pre-tokenized word.
static size_t wordpiece_match_tail(
    const WpVocab *v,
    const char *word,
    size_t word_len,
    size_t start,
    uint32_t *out_ids,
    size_t out_count,
    size_t max_out,
    size_t base_out_count
) {
    if (start >= word_len) {
        return out_count;
    }
    size_t max_end = word_len;
    if (max_end - start > WP_MAX_TOKEN_LEN) {
        max_end = start + WP_MAX_TOKEN_LEN;
    }

    int32_t found_id = -1;
    size_t found_end = start;
    bool is_cont = (start > 0);

    for (size_t end = max_end; end > start; end--) {
        int32_t tid = wp_vocab_lookup(v, word + start, end - start, is_cont);
        if (tid >= 0) {
            found_id = tid;
            found_end = end;
            break;
        }
    }

    if (found_id < 0) {
        // Any unmatched subword forces the whole word to [UNK]
        if (base_out_count < max_out) {
            out_ids[base_out_count] = WP_UNK_ID;
            return base_out_count + 1;
        }
        return base_out_count;
    }

    if (out_count < max_out) {
        out_ids[out_count] = (uint32_t)found_id;
        out_count++;
    }

    __attribute__((musttail))
    return wordpiece_match_tail(
        v, word, word_len, found_end, out_ids, out_count, max_out, base_out_count
    );
}

static size_t tokenize_words_tail(
    const WpVocab *v,
    const char *norm,
    size_t norm_len,
    size_t pos,
    uint32_t *out_ids,
    size_t out_count,
    size_t max_ids
) {
    while (pos < norm_len && norm[pos] == ' ') pos++;
    if (pos >= norm_len) {
        if (out_count < max_ids) out_ids[out_count++] = WP_SEP_ID;
        return out_count;
    }
    size_t end = pos;
    while (end < norm_len && norm[end] != ' ') end++;
    size_t wlen = end - pos;

    if (wlen > WP_MAX_INPUT_CHARS_PER_WORD) {
        if (out_count < max_ids) out_ids[out_count++] = WP_UNK_ID;
    } else {
        out_count = wordpiece_match_tail(
            v, norm + pos, wlen, 0, out_ids, out_count, max_ids, out_count
        );
    }

    __attribute__((musttail))
    return tokenize_words_tail(v, norm, norm_len, end, out_ids, out_count, max_ids);
}

size_t wp_tokenize_sequence(
    const WpVocab *v,
    const char *norm_text,
    size_t norm_len,
    uint32_t *out_ids,
    size_t max_ids
) {
    if (max_ids == 0) return 0;
    out_ids[0] = WP_CLS_ID;
    return tokenize_words_tail(v, norm_text, norm_len, 0, out_ids, 1, max_ids);
}

/// Compute deterministic quantized token-embedding projection using Wasm 3.0
/// `i32x4.relaxed_dot_i8x16_i7x16_add` so relaxed-simd integer dot-product
/// instructions are exercised in the token scoring pipeline.
int32_t wp_pool_embedding_dot(const uint32_t *ids, size_t count) {
    /* Split signed weights so each dot product uses an unsigned second operand. */
    const v128_t positive_weights = wasm_i8x16_const(7, 0, 11, 0, 13, 0, 5, 0, 3, 15, 0, 9, 0, 6, 0, 8);
    const v128_t negative_weights = wasm_i8x16_const(0, 5, 0, 3, 0, 9, 0, 7, 0, 0, 11, 0, 1, 0, 4, 0);
    const v128_t v_perm = wasm_i8x16_make(
        0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3
    );

    v128_t acc = wasm_i32x4_splat(0);
    for (size_t i = 0; i < count; i++) {
        uint32_t x = ids[i] * 2654435761u ^ (uint32_t)(i * 17u);
        v128_t raw = wasm_i32x4_splat((int32_t)x);
        v128_t bytes = wasm_i8x16_relaxed_swizzle(raw, v_perm);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(bytes, positive_weights, acc);
        v128_t negative = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(bytes, negative_weights, wasm_i32x4_splat(0));
        acc = wasm_i32x4_sub(acc, negative);
    }
    return wasm_i32x4_extract_lane(acc, 0) ^
           wasm_i32x4_extract_lane(acc, 1) ^
           wasm_i32x4_extract_lane(acc, 2) ^
           wasm_i32x4_extract_lane(acc, 3);
}
