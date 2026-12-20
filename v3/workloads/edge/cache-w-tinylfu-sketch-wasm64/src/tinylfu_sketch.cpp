#include "tinylfu_sketch.hpp"
#include "hash_util.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace wtiny {

static inline uint32_t next_pow2_u32(uint32_t x) {
    if (x <= 16) return 16;
    x--;
    x |= x >> 1;
    x |= x >> 2;
    x |= x >> 4;
    x |= x >> 8;
    x |= x >> 16;
    return x + 1;
}

bool TinyLfuSketch::init(uint32_t capacity) {
    // Caffeine sizing: sketch width = nextPow2(capacity) * 2, reset threshold = 10 * capacity
    width_ = next_pow2_u32(capacity * 2u);
    width_mask_ = width_ - 1u;
    row_bytes_ = width_ / 2u;

    uint32_t dk_bits = next_pow2_u32(capacity * 8u);
    dk_bits_mask_ = dk_bits - 1u;
    dk_words_ = dk_bits / 64u;

    table_ = static_cast<uint8_t*>(glorp_malloc(kRows * row_bytes_));
    doorkeeper_ = static_cast<uint64_t*>(glorp_malloc(dk_words_ * sizeof(uint64_t)));
    if (!table_ || !doorkeeper_) return false;

    reset_threshold_ = capacity * 10u;
    clear();
    return true;
}

void TinyLfuSketch::clear() {
    memset(table_, 0, kRows * row_bytes_);
    memset(doorkeeper_, 0, dk_words_ * sizeof(uint64_t));
    sample_size_ = 0;
    reset_count_ = 0;
    doorkeeper_hits_ = 0;
}

uint32_t TinyLfuSketch::get_nibble(uint32_t row, uint32_t col) const {
    uint8_t packed = table_[row * row_bytes_ + (col >> 1)];
    return (col & 1u) ? (packed >> 4) : (packed & 0x0Fu);
}

bool TinyLfuSketch::inc_nibble(uint32_t row, uint32_t col) {
    uint32_t byte_idx = row * row_bytes_ + (col >> 1);
    uint8_t packed = table_[byte_idx];
    if ((col & 1u) == 0) {
        uint8_t lo = packed & 0x0Fu;
        if (lo < 15u) {
            table_[byte_idx] = static_cast<uint8_t>((packed & 0xF0u) | (lo + 1u));
            return true;
        }
    } else {
        uint8_t hi = packed >> 4;
        if (hi < 15u) {
            table_[byte_idx] = static_cast<uint8_t>((packed & 0x0Fu) | ((hi + 1u) << 4));
            return true;
        }
    }
    return false;
}

void TinyLfuSketch::reset_counters() {
    // SWAR 4-bit counter halving: two nibbles per byte halved simultaneously
    const uint32_t total_bytes = kRows * row_bytes_;
    for (uint32_t i = 0; i < total_bytes; i++) {
        table_[i] = static_cast<uint8_t>((table_[i] >> 1) & 0x77u);
    }
    memset(doorkeeper_, 0, dk_words_ * sizeof(uint64_t));
    sample_size_ >>= 1;
    reset_count_++;
}

void TinyLfuSketch::increment(uint64_t key) {
    uint64_t h1 = hash_key64(key, 0x9E3779B97F4A7C15ULL);
    uint64_t h2 = hash_key64(key, 0xBF58476D1CE4E5B9ULL);

    uint32_t dk_b1 = static_cast<uint32_t>(h1) & dk_bits_mask_;
    uint32_t dk_b2 = static_cast<uint32_t>(h2 >> 16) & dk_bits_mask_;

    uint64_t m1 = 1ULL << (dk_b1 & 63u);
    uint64_t m2 = 1ULL << (dk_b2 & 63u);
    uint32_t w1 = dk_b1 >> 6;
    uint32_t w2 = dk_b2 >> 6;

    bool in_dk = ((doorkeeper_[w1] & m1) != 0) && ((doorkeeper_[w2] & m2) != 0);
    if (!in_dk) {
        doorkeeper_[w1] |= m1;
        doorkeeper_[w2] |= m2;
        sample_size_++;
        if (sample_size_ >= reset_threshold_) {
            reset_counters();
        }
        return;
    }

    doorkeeper_hits_++;
    bool added = false;
    uint32_t cols[4] = {
        static_cast<uint32_t>(h1) & width_mask_,
        static_cast<uint32_t>(h1 >> 32) & width_mask_,
        static_cast<uint32_t>(h2) & width_mask_,
        static_cast<uint32_t>(h2 >> 32) & width_mask_,
    };
    for (uint32_t r = 0; r < kRows; r++) {
        if (inc_nibble(r, cols[r])) added = true;
    }
    if (added) {
        sample_size_++;
        if (sample_size_ >= reset_threshold_) {
            reset_counters();
        }
    }
}

uint32_t TinyLfuSketch::estimate(uint64_t key) const {
    uint64_t h1 = hash_key64(key, 0x9E3779B97F4A7C15ULL);
    uint64_t h2 = hash_key64(key, 0xBF58476D1CE4E5B9ULL);

    uint32_t dk_b1 = static_cast<uint32_t>(h1) & dk_bits_mask_;
    uint32_t dk_b2 = static_cast<uint32_t>(h2 >> 16) & dk_bits_mask_;
    bool in_dk = ((doorkeeper_[dk_b1 >> 6] & (1ULL << (dk_b1 & 63u))) != 0) &&
                 ((doorkeeper_[dk_b2 >> 6] & (1ULL << (dk_b2 & 63u))) != 0);

    uint32_t cols[4] = {
        static_cast<uint32_t>(h1) & width_mask_,
        static_cast<uint32_t>(h1 >> 32) & width_mask_,
        static_cast<uint32_t>(h2) & width_mask_,
        static_cast<uint32_t>(h2 >> 32) & width_mask_,
    };

    uint32_t min_est = 15u;
    for (uint32_t r = 0; r < kRows; r++) {
        uint32_t v = get_nibble(r, cols[r]);
        if (v < min_est) min_est = v;
    }
    return min_est + (in_dk ? 1u : 0u);
}

} // namespace wtiny
