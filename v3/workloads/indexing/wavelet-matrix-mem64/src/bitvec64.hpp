#pragma once
#include <stddef.h>
#include <stdint.h>

struct BitVector64 {
    size_t n_bits = 0;
    size_t n_words = 0;
    size_t n_super = 0;
    uint64_t *words = nullptr;
    uint32_t *superblocks = nullptr; // cumulative popcount every 512 bits (8 words)
    uint16_t *blocks = nullptr;      // cumulative popcount within superblock per 64-bit word
    uint32_t total_ones = 0;

    void init(size_t n);
    void set_bit(size_t idx);
    void build_rank();

    bool access(size_t idx) const;
    size_t rank1(size_t pos) const; // count of 1s in [0, pos)
    size_t rank0(size_t pos) const { return pos - rank1(pos); }
    size_t select1(size_t k) const; // 0-indexed k-th 1-bit position
    size_t select0(size_t k) const; // 0-indexed k-th 0-bit position
};
