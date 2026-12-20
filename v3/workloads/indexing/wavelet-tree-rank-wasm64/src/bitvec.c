#include "bitvec.h"
#include "glorp_shim.h"

static inline uint32_t popcnt64(uint64_t x) {
    x = x - ((x >> 1) & 0x5555555555555555ULL);
    x = (x & 0x3333333333333333ULL) + ((x >> 2) & 0x3333333333333333ULL);
    x = (x + (x >> 4)) & 0x0F0F0F0F0F0F0F0FULL;
    return (uint32_t)((x * 0x0101010101010101ULL) >> 56);
}

static uint32_t select_in_word(uint64_t x, uint32_t k) {
    uint32_t pos = 0;
    uint32_t w32 = popcnt64(x & 0xFFFFFFFFULL);
    if (k >= w32) { k -= w32; pos += 32; x >>= 32; }
    uint32_t w16 = popcnt64(x & 0xFFFFULL);
    if (k >= w16) { k -= w16; pos += 16; x >>= 16; }
    uint32_t w8 = popcnt64(x & 0xFFULL);
    if (k >= w8) { k -= w8; pos += 8; x >>= 8; }
    uint32_t w4 = popcnt64(x & 0xFULL);
    if (k >= w4) { k -= w4; pos += 4; x >>= 4; }
    uint32_t w2 = popcnt64(x & 0x3ULL);
    if (k >= w2) { k -= w2; pos += 2; x >>= 2; }
    if (k >= (uint32_t)(x & 1ULL)) pos += 1;
    return pos;
}

void bv_init(BitVec *bv, uint32_t num_bits) {
    bv->num_bits = num_bits;
    bv->num_words = (num_bits + 63U) >> 6;
    if (bv->num_words == 0) bv->num_words = 1;
    uint32_t padded_words = ((bv->num_words + 3U) >> 2) << 2;
    bv->num_blocks = (padded_words >> 2) + 1U;
    bv->words = (uint64_t *)glorp_calloc(padded_words, sizeof(uint64_t));
    bv->checkpoints = (uint32_t *)glorp_calloc(bv->num_blocks, sizeof(uint32_t));
    bv->total_ones = 0;
}

void bv_free(BitVec *bv) {
    if (bv->words) { glorp_free(bv->words); bv->words = NULL; }
    if (bv->checkpoints) { glorp_free(bv->checkpoints); bv->checkpoints = NULL; }
}

void bv_build_index(BitVec *bv) {
    uint32_t rem = bv->num_bits & 63U;
    if (rem != 0 && bv->num_words > 0) {
        bv->words[bv->num_words - 1] &= (1ULL << rem) - 1ULL;
    }
    uint32_t real_blocks = bv->num_blocks - 1U;
    uint32_t acc = 0;
    for (uint32_t b = 0; b < real_blocks; b++) {
        bv->checkpoints[b] = acc;
        uint32_t base = b << 2;
        acc += popcnt64(bv->words[base + 0]);
        acc += popcnt64(bv->words[base + 1]);
        acc += popcnt64(bv->words[base + 2]);
        acc += popcnt64(bv->words[base + 3]);
    }
    bv->checkpoints[real_blocks] = acc;
    bv->total_ones = acc;
}

uint32_t bv_rank1(const BitVec *bv, uint32_t pos) {
    if (pos >= bv->num_bits) return bv->total_ones;
    uint32_t w = pos >> 6;
    uint32_t b = w >> 2;
    uint32_t sub = w & 3U;
    uint32_t cnt = bv->checkpoints[b];
    uint32_t base = b << 2;
    for (uint32_t i = 0; i < sub; i++) {
        cnt += popcnt64(bv->words[base + i]);
    }
    uint64_t mask = (1ULL << (pos & 63U)) - 1ULL;
    return cnt + popcnt64(bv->words[w] & mask);
}

uint32_t bv_select1(const BitVec *bv, uint32_t k) {
    if (k >= bv->total_ones) return bv->num_bits;
    uint32_t lo = 0, hi = bv->num_blocks - 2U;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo + 1U) >> 1);
        if (bv->checkpoints[mid] <= k) lo = mid;
        else hi = mid - 1U;
    }
    uint32_t rem = k - bv->checkpoints[lo];
    uint32_t base = lo << 2;
    for (uint32_t j = 0; j < 4U; j++) {
        uint64_t w = bv->words[base + j];
        uint32_t pc = popcnt64(w);
        if (rem < pc) {
            return ((base + j) << 6) + select_in_word(w, rem);
        }
        rem -= pc;
    }
    return bv->num_bits;
}

uint32_t bv_select0(const BitVec *bv, uint32_t k) {
    uint32_t total_zeros = bv->num_bits - bv->total_ones;
    if (k >= total_zeros) return bv->num_bits;
    uint32_t lo = 0, hi = bv->num_blocks - 2U;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo + 1U) >> 1);
        uint32_t zeros_before = (mid << 8) - bv->checkpoints[mid];
        if (zeros_before <= k) lo = mid;
        else hi = mid - 1U;
    }
    uint32_t rem = k - ((lo << 8) - bv->checkpoints[lo]);
    uint32_t base = lo << 2;
    for (uint32_t j = 0; j < 4U; j++) {
        uint64_t zw = ~bv->words[base + j];
        uint32_t pc = popcnt64(zw);
        if (rem < pc) {
            return ((base + j) << 6) + select_in_word(zw, rem);
        }
        rem -= pc;
    }
    return bv->num_bits;
}
