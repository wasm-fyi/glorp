#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "clmm_pool.hpp"

static uint64_t hash_u256(uint64_t seed, const U256& v) {
    return XXH64(v.w, sizeof(v.w), seed);
}

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = 0x243F6A8885A308D3ULL;

    struct PoolCfg { int32_t spacing; uint32_t fee; int32_t initTick; };
    static const PoolCfg cfgs[3] = {
        { 10,   500,   120 },
        { 60,  3000, -1800 },
        { 200, 10000, 2400 }
    };

    for (int p = 0; p < 3; p++) {
        ClmmPool* pool = (ClmmPool*)glorp_calloc(1, sizeof(ClmmPool));
        pool->init(cfgs[p].spacing, cfgs[p].fee, getSqrtRatioAtTick(cfgs[p].initTick));

        int32_t sp = cfgs[p].spacing;
        /* Mint 16 overlapping concentrated liquidity positions around current tick */
        for (int i = 0; i < 16; i++) {
            int32_t center = cfgs[p].initTick + (i - 8) * sp * 2;
            int32_t lo = ((center - sp * (3 + (i % 5))) / sp) * sp;
            int32_t hi = ((center + sp * (4 + (i % 4))) / sp) * sp;
            if (lo < -4000 * sp) lo = -4000 * sp;
            if (hi >  4000 * sp) hi =  4000 * sp;
            uint64_t a0 = 0, a1 = 0;
            uint64_t liq = 500000000ULL + (uint64_t)i * 125000000ULL;
            pool->mint((uint32_t)(i % 6u) + 1u, lo, hi, liq, a0, a1);
            acc = glorp_fnv1a64_u64(acc, a0 ^ (a1 << 1));
        }

        U256 minLimit = getSqrtRatioAtTick(-3800 * sp);
        U256 maxLimit = getSqrtRatioAtTick( 3800 * sp);

        /* Execute 60 multi-tick swaps alternating exact-in/exact-out & directions */
        uint64_t rng = 0xCAFEBABE12345678ULL ^ (uint64_t)p;
        for (int s = 0; s < 60; s++) {
            uint64_t r = glorp_splitmix64(&rng);
            bool zeroForOne = (r & 1ULL) != 0;
            bool exactIn = ((r >> 1) & 3ULL) != 0;
            int64_t amt = (int64_t)(250000ULL + (r % 9000000ULL));
            if (!exactIn) amt = -amt / 2;

            SwapReceipt rec = pool->swap(zeroForOne, amt, zeroForOne ? minLimit : maxLimit);
            acc = glorp_fnv1a64_u64(acc, (uint64_t)rec.amount0);
            acc = glorp_fnv1a64_u64(acc, (uint64_t)rec.amount1);
            acc = glorp_fnv1a64_u64(acc, ((uint64_t)rec.ticksCrossed << 32) | (uint32_t)rec.finalTick);
            acc = hash_u256(acc, rec.finalSqrtPriceX96);

            /* Periodically burn & collect LP fees mid-stream */
            if ((s % 15) == 14) {
                int idx = s / 15;
                int32_t center = cfgs[p].initTick + (idx - 8) * sp * 2;
                int32_t lo = ((center - sp * (3 + (idx % 5))) / sp) * sp;
                int32_t hi = ((center + sp * (4 + (idx % 4))) / sp) * sp;
                uint64_t b0 = 0, b1 = 0, c0 = 0, c1 = 0;
                pool->burn((uint32_t)(idx % 6u) + 1u, lo, hi, 100000000ULL, b0, b1);
                pool->collect((uint32_t)(idx % 6u) + 1u, lo, hi, c0, c1);
                acc = glorp_fnv1a64_u64(acc, b0 + b1 + c0 + c1);
            }
        }

        acc = hash_u256(acc, pool->feeGrowthGlobal0X128);
        acc = hash_u256(acc, pool->feeGrowthGlobal1X128);
        acc = hash_u256(acc, pool->slot0.sqrtPriceX96);
    }

    return acc;
}
