#pragma once
#include "bitvec64.hpp"

struct FreqItem {
    uint32_t sym;
    uint32_t count;
};

struct WaveletMatrix64 {
    size_t n = 0;
    uint32_t bits = 0;
    BitVector64 *levels = nullptr;
    size_t *zeros = nullptr;

    void build(const uint32_t *data, size_t len, uint32_t bit_width);
    uint32_t access(size_t i) const;
    size_t rank(uint32_t sym, size_t pos) const; // count of sym in [0, pos)
    size_t select(uint32_t sym, size_t k) const; // position of k-th (0-indexed) sym
    uint32_t quantile(size_t l, size_t r, size_t k) const; // k-th smallest in [l, r)
    size_t range_count(size_t l, size_t r, uint32_t lo_val, uint32_t hi_val) const; // in [lo_val, hi_val)
    uint32_t top_k(size_t l, size_t r, uint32_t k, FreqItem *out) const;
    uint32_t range_intersect(size_t l1, size_t r1, size_t l2, size_t r2,
                             uint32_t *out_syms, uint32_t max_out) const;
};
