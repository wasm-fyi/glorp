#ifndef WAVELET_H
#define WAVELET_H

#include "bitvec.h"

typedef struct {
    uint32_t lo;
    uint32_t hi;
    uint32_t mid;
    uint32_t len;
    int32_t left;
    int32_t right;
    int32_t parent;
    uint8_t is_right;
    BitVec bv;
} WTNode;

typedef struct {
    WTNode *nodes;
    int32_t *leaf_of;
    uint32_t num_nodes;
    uint32_t max_nodes;
    uint32_t sigma;
    uint32_t n;
    int32_t root;
} WaveletTree;

void wt_build(WaveletTree *wt, const uint32_t *data, uint32_t n, uint32_t sigma);
void wt_free(WaveletTree *wt);

uint32_t wt_access(const WaveletTree *wt, uint32_t idx);
uint32_t wt_rank(const WaveletTree *wt, uint32_t sym, uint32_t pos);
uint32_t wt_select(const WaveletTree *wt, uint32_t sym, uint32_t k);
uint32_t wt_quantile(const WaveletTree *wt, uint32_t l, uint32_t r, uint32_t k);
uint32_t wt_range_count(const WaveletTree *wt, uint32_t l, uint32_t r, uint32_t x, uint32_t y);

#endif
