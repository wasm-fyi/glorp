#ifndef BS_SIMD_H
#define BS_SIMD_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    float *spot;
    float *strike;
    float *expiry;
    float *rate;
    float *vol;
    float *call_px;
    float *put_px;
    float *call_delta;
    float *vega;
    size_t count; /* Must be a multiple of 4 */
} OptionChainSOA;

OptionChainSOA bs_chain_alloc(size_t count);
void bs_chain_populate(OptionChainSOA *chain, uint64_t seed, float spot_center, float vol_shift, float rate_base);
void bs_chain_price_simd(OptionChainSOA *chain);
uint64_t bs_chain_verify_and_hash(const OptionChainSOA *chain, uint64_t h);

#endif
