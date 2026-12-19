#include "morton.hpp"
#include "xxhash.h"
#include <string.h>
#include <wasm_simd128.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

MortonFilter::MortonFilter(uint32_t num_blocks)
    : num_blocks_(num_blocks),
      num_buckets_(num_blocks * 16u),
      bucket_mask_(num_blocks * 16u - 1u),
      overflow_len_(0),
      overflow_cap_(512u),
      rng_state_(0x9E3779B9u) {
    blocks_ = (MortonBlock *)glorp_calloc(num_blocks_, sizeof(MortonBlock));
    overflow_ = (OverflowEntry *)glorp_malloc(overflow_cap_ * sizeof(OverflowEntry));
    memset(&stats_, 0, sizeof(stats_));
}

MortonFilter::~MortonFilter() {
    glorp_free(blocks_);
    glorp_free(overflow_);
}

void MortonFilter::hash_key(uint64_t key, uint32_t &b1, uint8_t &fp) const {
    uint64_t h = XXH64(&key, sizeof(key), 0x517CC1B727220A95ULL);
    b1 = (uint32_t)(h & bucket_mask_);
    uint8_t raw_fp = (uint8_t)((h >> 56) & 0xFFu);
    fp = (raw_fp == 0u) ? 1u : raw_fp;
}

uint32_t MortonFilter::alt_bucket(uint32_t b, uint8_t fp) const {
    /* Murmur/SplitMix style involution on 8-bit fingerprint */
    uint32_t x = (uint32_t)fp * 0x5bd1e995u;
    x ^= x >> 15;
    x *= 0x27d4eb2du;
    uint32_t delta = (x & bucket_mask_) | 1u;
    return b ^ delta;
}

uint32_t MortonFilter::fca_offset(const MortonBlock &blk, uint32_t lb) const {
    /* SIMD128 nibble-sum prefix up to local bucket lb (0..15) */
    v128_t packed = wasm_v128_load64_zero(blk.fca);
    v128_t lo_nib = wasm_v128_and(packed, wasm_i8x16_splat(0x0F));
    v128_t hi_nib = wasm_v128_and(wasm_u16x8_shr(packed, 4), wasm_i8x16_splat(0x0F));
    /* Interleave lo and hi nibbles into 16 lanes */
    v128_t full = wasm_i8x16_shuffle(lo_nib, hi_nib,
                                     0, 16, 1, 17, 2, 18, 3, 19,
                                     4, 20, 5, 21, 6, 22, 7, 23);
    alignas(16) static const uint8_t idx_vec[16] = {
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    };
    v128_t v_idx = wasm_v128_load(idx_vec);
    v128_t v_lb = wasm_i8x16_splat((int8_t)lb);
    v128_t mask = wasm_u8x16_lt(v_idx, v_lb);
    v128_t masked = wasm_v128_and(full, mask);
    v128_t sum16 = wasm_u16x8_extadd_pairwise_u8x16(masked);
    v128_t sum32 = wasm_u32x4_extadd_pairwise_u16x8(sum16);
    uint32_t total = (uint32_t)wasm_u32x4_extract_lane(sum32, 0) +
                     (uint32_t)wasm_u32x4_extract_lane(sum32, 1) +
                     (uint32_t)wasm_u32x4_extract_lane(sum32, 2) +
                     (uint32_t)wasm_u32x4_extract_lane(sum32, 3);
    return total;
}

bool MortonFilter::simd_block_contains(const MortonBlock &blk, uint32_t off, uint32_t len, uint8_t fp) const {
    if (len == 0u) return false;
    v128_t target = wasm_i8x16_splat((int8_t)fp);
    v128_t b0 = wasm_v128_load(blk.fsa);
    v128_t b1 = wasm_v128_load(blk.fsa + 16);
    v128_t b2 = wasm_v128_load(blk.fsa + 32);

    uint64_t m0 = (uint64_t)(uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(b0, target));
    uint64_t m1 = (uint64_t)(uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(b1, target));
    uint64_t m2 = (uint64_t)(uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(b2, target));
    uint64_t all_matches = m0 | (m1 << 16) | (m2 << 32);

    uint64_t range_mask = ((1ULL << len) - 1ULL) << off;
    return (all_matches & range_mask) != 0ULL;
}

bool MortonFilter::block_append(uint32_t bucket, uint8_t fp) {
    MortonBlock &blk = blocks_[bucket >> 4];
    uint32_t lb = bucket & 15u;
    uint8_t len = get_fca(blk, lb);
    if (blk.total_fp >= 48u || len >= 15u) {
        return false;
    }
    uint32_t off = fca_offset(blk, lb);
    uint32_t ins = off + len;
    if (ins < blk.total_fp) {
        memmove(blk.fsa + ins + 1u, blk.fsa + ins, blk.total_fp - ins);
    }
    blk.fsa[ins] = fp;
    set_fca(blk, lb, (uint8_t)(len + 1u));
    blk.total_fp++;
    return true;
}

bool MortonFilter::block_erase(uint32_t bucket, uint8_t fp) {
    MortonBlock &blk = blocks_[bucket >> 4];
    uint32_t lb = bucket & 15u;
    uint8_t len = get_fca(blk, lb);
    if (len == 0u) return false;
    uint32_t off = fca_offset(blk, lb);
    for (uint32_t i = 0; i < len; i++) {
        if (blk.fsa[off + i] == fp) {
            uint32_t pos = off + i;
            if (pos + 1u < blk.total_fp) {
                memmove(blk.fsa + pos, blk.fsa + pos + 1u, blk.total_fp - (pos + 1u));
            }
            blk.total_fp--;
            blk.fsa[blk.total_fp] = 0u;
            set_fca(blk, lb, (uint8_t)(len - 1u));
            return true;
        }
    }
    return false;
}

void MortonFilter::push_overflow(uint32_t bucket, uint8_t fp) {
    if (overflow_len_ >= overflow_cap_) {
        uint32_t new_cap = overflow_cap_ * 2u;
        OverflowEntry *np = (OverflowEntry *)glorp_realloc(overflow_, new_cap * sizeof(OverflowEntry));
        overflow_ = np;
        overflow_cap_ = new_cap;
    }
    overflow_[overflow_len_++] = OverflowEntry{bucket, fp};
    stats_.overflow_count++;
}

bool MortonFilter::overflow_contains(uint32_t bucket, uint8_t fp) const {
    for (uint32_t i = 0; i < overflow_len_; i++) {
        if (overflow_[i].bucket == bucket && overflow_[i].fp == fp) {
            return true;
        }
    }
    return false;
}

bool MortonFilter::overflow_erase(uint32_t bucket, uint8_t fp) {
    for (uint32_t i = 0; i < overflow_len_; i++) {
        if (overflow_[i].bucket == bucket && overflow_[i].fp == fp) {
            overflow_[i] = overflow_[--overflow_len_];
            return true;
        }
    }
    return false;
}

bool MortonFilter::insert(uint64_t key) {
    uint32_t b1 = 0;
    uint8_t fp = 0;
    hash_key(key, b1, fp);

    if (block_append(b1, fp)) {
        stats_.inserted_primary++;
        return true;
    }

    /* Mark primary bucket overflow in OTA */
    blocks_[b1 >> 4].ota |= (1u << (b1 & 15u));

    uint32_t b2 = alt_bucket(b1, fp);
    if (block_append(b2, fp)) {
        stats_.inserted_secondary++;
        return true;
    }

    /* Bounded cuckoo eviction loop across compressed blocks */
    uint32_t cur_b = b2;
    uint8_t cur_fp = fp;
    for (uint32_t kick = 0; kick < 64u; kick++) {
        rng_state_ ^= rng_state_ << 13;
        rng_state_ ^= rng_state_ >> 17;
        rng_state_ ^= rng_state_ << 5;

        MortonBlock &blk = blocks_[cur_b >> 4];
        uint32_t lb = cur_b & 15u;
        uint8_t len = get_fca(blk, lb);

        /* If current local bucket is empty, pick any non-empty local bucket in the block to free an FSA slot */
        uint32_t victim_lb = lb;
        if (len == 0u) {
            for (uint32_t probe = 0; probe < 16u; probe++) {
                uint32_t cand = (lb + probe) & 15u;
                if (get_fca(blk, cand) > 0u) {
                    victim_lb = cand;
                    break;
                }
            }
            len = get_fca(blk, victim_lb);
            if (len == 0u) break;
        }

        uint32_t victim_global_b = (cur_b & ~15u) | victim_lb;
        uint32_t off = fca_offset(blk, victim_lb);
        uint32_t slot = off + (rng_state_ % len);
        uint8_t victim_fp = blk.fsa[slot];

        /* Replace victim in-place if same local bucket, else erase victim and append cur_fp */
        if (victim_lb == lb) {
            blk.fsa[slot] = cur_fp;
        } else {
            if (slot + 1u < blk.total_fp) {
                memmove(blk.fsa + slot, blk.fsa + slot + 1u, blk.total_fp - (slot + 1u));
            }
            blk.total_fp--;
            set_fca(blk, victim_lb, (uint8_t)(len - 1u));
            if (!block_append(cur_b, cur_fp)) {
                blk.ota |= (1u << lb);
                push_overflow(cur_b, cur_fp);
                return true;
            }
        }

        /* Mark evicted victim's bucket OTA bit */
        blk.ota |= (1u << victim_lb);
        stats_.cuckoo_kicks++;

        uint32_t next_b = alt_bucket(victim_global_b, victim_fp);
        if (block_append(next_b, victim_fp)) {
            return true;
        }
        blocks_[next_b >> 4].ota |= (1u << (next_b & 15u));
        cur_b = next_b;
        cur_fp = victim_fp;
    }

    blocks_[cur_b >> 4].ota |= (1u << (cur_b & 15u));
    push_overflow(cur_b, cur_fp);
    return true;
}

bool MortonFilter::contains(uint64_t key, bool &ota_short_circuited) const {
    ota_short_circuited = false;
    uint32_t b1 = 0;
    uint8_t fp = 0;
    hash_key(key, b1, fp);

    const MortonBlock &blk1 = blocks_[b1 >> 4];
    uint32_t lb1 = b1 & 15u;
    uint8_t len1 = get_fca(blk1, lb1);
    if (len1 > 0u) {
        uint32_t off1 = fca_offset(blk1, lb1);
        if (simd_block_contains(blk1, off1, len1, fp)) {
            return true;
        }
    }

    /* OTA bit == 0 guarantees key was never spilled from b1 */
    if ((blk1.ota & (1u << lb1)) == 0u) {
        ota_short_circuited = true;
        stats_.ota_short_circuits++;
        return false;
    }

    uint32_t b2 = alt_bucket(b1, fp);
    const MortonBlock &blk2 = blocks_[b2 >> 4];
    uint32_t lb2 = b2 & 15u;
    uint8_t len2 = get_fca(blk2, lb2);
    if (len2 > 0u) {
        uint32_t off2 = fca_offset(blk2, lb2);
        if (simd_block_contains(blk2, off2, len2, fp)) {
            return true;
        }
    }

    if ((blk2.ota & (1u << lb2)) != 0u) {
        if (overflow_contains(b1, fp) || overflow_contains(b2, fp)) {
            return true;
        }
    }
    return false;
}

bool MortonFilter::remove(uint64_t key) {
    uint32_t b1 = 0;
    uint8_t fp = 0;
    hash_key(key, b1, fp);

    if (block_erase(b1, fp)) return true;
    if ((blocks_[b1 >> 4].ota & (1u << (b1 & 15u))) == 0u) return false;

    uint32_t b2 = alt_bucket(b1, fp);
    if (block_erase(b2, fp)) return true;

    if (overflow_erase(b1, fp)) return true;
    if (overflow_erase(b2, fp)) return true;
    return false;
}
