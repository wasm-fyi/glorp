#ifndef BITVEC_H
#define BITVEC_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    uint64_t *words;
    uint32_t *checkpoints; // prefix popcount before each 4-word (256-bit) block
    uint32_t num_bits;
    uint32_t num_words;
    uint32_t num_blocks;
    uint32_t total_ones;
} BitVec;

void bv_init(BitVec *bv, uint32_t num_bits);
void bv_free(BitVec *bv);
static inline void bv_set_bit(BitVec *bv, uint32_t pos) {
    bv->words[pos >> 6] |= (1ULL << (pos & 63));
}
static inline uint32_t bv_get_bit(const BitVec *bv, uint32_t pos) {
    return (uint32_t)((bv->words[pos >> 6] >> (pos & 63)) & 1ULL);
}
void bv_build_index(BitVec *bv);

uint32_t bv_rank1(const BitVec *bv, uint32_t pos);
static inline uint32_t bv_rank0(const BitVec *bv, uint32_t pos) {
    if (pos > bv->num_bits) pos = bv->num_bits;
    return pos - bv_rank1(bv, pos);
}
uint32_t bv_select1(const BitVec *bv, uint32_t k);
uint32_t bv_select0(const BitVec *bv, uint32_t k);

#endif
