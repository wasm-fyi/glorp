#include "simd_hash.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

#define HASH_BITS 12
#define HASH_SIZE (1u << HASH_BITS)
#define HASH_MASK (HASH_SIZE - 1u)

static inline uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0]
         | ((uint32_t)p[1] << 8)
         | ((uint32_t)p[2] << 16)
         | ((uint32_t)p[3] << 24);
}

/* Count matching bytes starting at a and b (up to max_len) using SIMD128 16-byte compares */
static inline size_t simd_match_len(const uint8_t *a, const uint8_t *b, size_t max_len) {
    size_t matched = 0;
    while (matched + 16u <= max_len) {
        v128_t va = wasm_v128_load(a + matched);
        v128_t vb = wasm_v128_load(b + matched);
        v128_t eq = wasm_i8x16_eq(va, vb);
        int mask = wasm_i8x16_bitmask(eq);
        if (mask != 0xFFFF) {
            uint32_t diff = (uint32_t)(~mask & 0xFFFF);
            return matched + (size_t)__builtin_ctz(diff);
        }
        matched += 16u;
    }
    while (matched < max_len && a[matched] == b[matched]) {
        matched++;
    }
    return matched;
}

SimdMatchStats simd_hash_chain_analyze(const uint8_t *data, size_t len) {
    SimdMatchStats st = { 0, 0, 0, 0, glorp_fnv1a64_init() };
    if (len < 16u) return st;

    uint32_t *head = (uint32_t *)glorp_calloc(HASH_SIZE, sizeof(uint32_t));
    uint32_t *prev = (uint32_t *)glorp_calloc(HASH_SIZE, sizeof(uint32_t));
    if (!head || !prev) {
        glorp_free(head);
        glorp_free(prev);
        return st;
    }

    /* Zstd-style 3-repeat-offset history */
    uint32_t rep[3] = { 1u, 4u, 8u };
    const v128_t prime_vec = wasm_i32x4_splat((int32_t)2654435761u);
    v128_t digest_vec = wasm_i32x4_const(0x243F6A88, 0x85A308D3, 0x13198A2E, 0x03707344);

    size_t pos = 0;
    while (pos + 20u <= len) {
        /* Compute 4 consecutive 4-byte LZ77 hashes in parallel via SIMD128 */
        uint32_t w0 = read_u32_le(data + pos);
        uint32_t w1 = read_u32_le(data + pos + 1u);
        uint32_t w2 = read_u32_le(data + pos + 2u);
        uint32_t w3 = read_u32_le(data + pos + 3u);

        v128_t words = wasm_i32x4_make((int32_t)w0, (int32_t)w1, (int32_t)w2, (int32_t)w3);
        v128_t hashes = wasm_u32x4_shr(wasm_i32x4_mul(words, prime_vec), 32 - HASH_BITS);
        digest_vec = wasm_v128_xor(wasm_i32x4_add(digest_vec, hashes), words);

        uint32_t h0 = (uint32_t)wasm_i32x4_extract_lane(hashes, 0) & HASH_MASK;
        uint32_t h1 = (uint32_t)wasm_i32x4_extract_lane(hashes, 1) & HASH_MASK;
        uint32_t h2 = (uint32_t)wasm_i32x4_extract_lane(hashes, 2) & HASH_MASK;
        uint32_t h3 = (uint32_t)wasm_i32x4_extract_lane(hashes, 3) & HASH_MASK;

        size_t best_len = 0;
        uint32_t best_off = 0;
        int used_rep = 0;

        /* Check 3-repeat offsets first (Zstd repeat-offset optimization) */
        for (int r = 0; r < 3; r++) {
            uint32_t off = rep[r];
            if (off > 0 && off <= pos) {
                size_t m = simd_match_len(data + pos, data + pos - off, len - pos);
                if (m >= 4u && m > best_len) {
                    best_len = m;
                    best_off = off;
                    used_rep = r + 1;
                }
            }
        }

        /* Probe 2-entry hash chain at h0 */
        uint32_t cand0 = head[h0];
        uint32_t cand1 = prev[h0];
        if (cand0 > 0 && cand0 <= pos) {
            size_t ref = (size_t)(cand0 - 1u);
            if (ref < pos && pos - ref <= 32768u) {
                size_t m = simd_match_len(data + pos, data + ref, len - pos);
                if (m >= 4u && m > best_len) {
                    best_len = m;
                    best_off = (uint32_t)(pos - ref);
                    used_rep = 0;
                }
            }
        }
        if (cand1 > 0 && cand1 <= pos) {
            size_t ref = (size_t)(cand1 - 1u);
            if (ref < pos && pos - ref <= 32768u) {
                size_t m = simd_match_len(data + pos, data + ref, len - pos);
                if (m >= 4u && m > best_len) {
                    best_len = m;
                    best_off = (uint32_t)(pos - ref);
                    used_rep = 0;
                }
            }
        }

        /* Update hash chains for the 4 hashed positions */
        prev[h0] = head[h0]; head[h0] = (uint32_t)(pos + 1u);
        prev[h1] = head[h1]; head[h1] = (uint32_t)(pos + 2u);
        prev[h2] = head[h2]; head[h2] = (uint32_t)(pos + 3u);
        prev[h3] = head[h3]; head[h3] = (uint32_t)(pos + 4u);

        if (best_len >= 4u) {
            st.match_hits++;
            st.total_match_bytes += (uint32_t)best_len;
            if (best_len >= 16u) st.long_matches++;
            if (used_rep > 0) {
                st.repeat_offset_hits++;
                if (used_rep == 2) {
                    uint32_t tmp = rep[1]; rep[1] = rep[0]; rep[0] = tmp;
                } else if (used_rep == 3) {
                    uint32_t tmp = rep[2]; rep[2] = rep[1]; rep[1] = rep[0]; rep[0] = tmp;
                }
            } else {
                rep[2] = rep[1];
                rep[1] = rep[0];
                rep[0] = best_off;
            }
            pos += best_len;
        } else {
            pos += 4u;
        }
    }

    uint64_t h = st.hash_digest;
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)wasm_i32x4_extract_lane(digest_vec, 0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)wasm_i32x4_extract_lane(digest_vec, 1));
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)wasm_i32x4_extract_lane(digest_vec, 2));
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)wasm_i32x4_extract_lane(digest_vec, 3));
    st.hash_digest = h;

    glorp_free(head);
    glorp_free(prev);
    return st;
}

int simd_verify_equal(const uint8_t *a, const uint8_t *b, size_t len) {
    size_t i = 0;
    while (i + 16u <= len) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        if (!wasm_i8x16_all_true(wasm_i8x16_eq(va, vb))) {
            return 0;
        }
        i += 16u;
    }
    for (; i < len; i++) {
        if (a[i] != b[i]) return 0;
    }
    return 1;
}

uint64_t simd_mix_checksum(uint64_t h, const uint8_t *data, size_t len) {
    v128_t acc = wasm_i64x2_make((int64_t)h, (int64_t)(h ^ 0x9E3779B97F4A7C15ULL));
    const v128_t mul_c = wasm_i32x4_splat((int32_t)16777619u);

    size_t i = 0;
    while (i + 16u <= len) {
        v128_t chunk = wasm_v128_load(data + i);
        acc = wasm_v128_xor(acc, chunk);
        acc = wasm_i32x4_mul(acc, mul_c);
        acc = wasm_v128_xor(acc, wasm_u32x4_shr(acc, 13));
        i += 16u;
    }

    uint64_t lo = (uint64_t)wasm_i64x2_extract_lane(acc, 0);
    uint64_t hi = (uint64_t)wasm_i64x2_extract_lane(acc, 1);
    h = glorp_fnv1a64_u64(h, lo);
    h = glorp_fnv1a64_u64(h, hi);
    if (i < len) {
        h = glorp_fnv1a64_bytes(h, data + i, len - i);
    }
    return h;
}
