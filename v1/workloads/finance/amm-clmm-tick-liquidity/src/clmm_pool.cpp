#include "clmm_pool.hpp"
#include "glorp_shim.h"
#include "string.h"

namespace {

int32_t floor_div(int32_t a, int32_t b) {
    int32_t q = a / b;
    int32_t r = a % b;
    if (r != 0 && ((r < 0) != (b < 0))) q--;
    return q;
}

/* Most significant set bit index [0..255] or -1 if zero */
int msb_256(const Word256& w, uint32_t max_bit) {
    uint32_t max_limb = max_bit / 64u;
    uint32_t top_bit = max_bit % 64u;
    for (int l = (int)max_limb; l >= 0; l--) {
        uint64_t v = w.limbs[l];
        if (l == (int)max_limb && top_bit < 63u) {
            v &= ((1ULL << (top_bit + 1u)) - 1ULL);
        }
        if (v != 0) {
            return l * 64 + (63 - __builtin_clzll(v));
        }
    }
    return -1;
}

/* Least significant set bit index [0..255] from min_bit upwards, or -1 */
int lsb_256(const Word256& w, uint32_t min_bit) {
    uint32_t min_limb = min_bit / 64u;
    uint32_t bot_bit = min_bit % 64u;
    for (uint32_t l = min_limb; l < 4u; l++) {
        uint64_t v = w.limbs[l];
        if (l == min_limb && bot_bit > 0) {
            v &= (~0ULL << bot_bit);
        }
        if (v != 0) {
            return (int)l * 64 + __builtin_ctzll(v);
        }
    }
    return -1;
}

} // namespace

void ClmmPool::init(int32_t spacing, uint32_t fee, const U256& initialSqrtPrice) {
    maxPositions = 64;
    tickSpacing = spacing;
    feePips = fee;
    liquidity = 0;
    feeGrowthGlobal0X128 = U256::zero();
    feeGrowthGlobal1X128 = U256::zero();
    memset(bitmap, 0, sizeof(bitmap));

    ticks = (TickInfo*)glorp_calloc(POOL_TICK_SLOTS, sizeof(TickInfo));
    positions = (PositionInfo*)glorp_calloc(maxPositions, sizeof(PositionInfo));

    slot0.sqrtPriceX96 = initialSqrtPrice;
    slot0.tick = getTickAtSqrtRatio(initialSqrtPrice);
}

void ClmmPool::flipTick(int32_t tick) {
    int32_t compressed = floor_div(tick, tickSpacing);
    int32_t shifted = compressed + 4096;
    if (shifted < 0 || shifted >= (int32_t)POOL_TICK_SLOTS) return;
    uint32_t wordPos = (uint32_t)shifted >> 8;
    uint32_t bitPos = (uint32_t)shifted & 255u;
    bitmap[wordPos].limbs[bitPos >> 6] ^= (1ULL << (bitPos & 63u));
}

void ClmmPool::nextInitializedTickWithinOneWord(int32_t tick, bool lte, int32_t& nextTick, bool& initialized) const {
    int32_t compressed = floor_div(tick, tickSpacing);
    if (lte) {
        int32_t shifted = compressed + 4096;
        if (shifted < 0) {
            nextTick = -4096 * tickSpacing;
            initialized = false;
            return;
        }
        if (shifted >= (int32_t)POOL_TICK_SLOTS) shifted = (int32_t)POOL_TICK_SLOTS - 1;
        uint32_t wordPos = (uint32_t)shifted >> 8;
        uint32_t bitPos = (uint32_t)shifted & 255u;
        int found = msb_256(bitmap[wordPos], bitPos);
        initialized = (found >= 0);
        int32_t targetComp = initialized
            ? (compressed - (int32_t)(bitPos - (uint32_t)found))
            : (compressed - (int32_t)bitPos);
        nextTick = targetComp * tickSpacing;
    } else {
        int32_t shifted = compressed + 1 + 4096;
        if (shifted >= (int32_t)POOL_TICK_SLOTS) {
            nextTick = 4095 * tickSpacing;
            initialized = false;
            return;
        }
        if (shifted < 0) shifted = 0;
        uint32_t wordPos = (uint32_t)shifted >> 8;
        uint32_t bitPos = (uint32_t)shifted & 255u;
        int found = lsb_256(bitmap[wordPos], bitPos);
        initialized = (found >= 0);
        int32_t targetComp = initialized
            ? (compressed + 1 + (int32_t)((uint32_t)found - bitPos))
            : (compressed + 1 + (int32_t)(255u - bitPos));
        nextTick = targetComp * tickSpacing;
    }
}

bool ClmmPool::updateTick(int32_t tick, int32_t tickCurrent, int64_t liquidityDelta, bool upper) {
    int32_t idx = floor_div(tick, tickSpacing) + 4096;
    if (idx < 0 || idx >= (int32_t)POOL_TICK_SLOTS) return false;
    TickInfo& info = ticks[idx];
    uint64_t grossBefore = info.liquidityGross;
    uint64_t grossAfter = (liquidityDelta >= 0)
        ? (grossBefore + (uint64_t)liquidityDelta)
        : (grossBefore - (uint64_t)(-liquidityDelta));

    bool flipped = (grossAfter == 0) != (grossBefore == 0);
    if (grossBefore == 0) {
        if (tick <= tickCurrent) {
            info.feeGrowthOutside0X128 = feeGrowthGlobal0X128;
            info.feeGrowthOutside1X128 = feeGrowthGlobal1X128;
        }
        info.initialized = true;
    }
    info.liquidityGross = grossAfter;
    info.liquidityNet = upper ? (info.liquidityNet - liquidityDelta) : (info.liquidityNet + liquidityDelta);
    if (grossAfter == 0) {
        info.initialized = false;
    }
    return flipped;
}

int64_t ClmmPool::crossTick(int32_t tick) {
    int32_t idx = floor_div(tick, tickSpacing) + 4096;
    if (idx < 0 || idx >= (int32_t)POOL_TICK_SLOTS) return 0;
    TickInfo& info = ticks[idx];
    info.feeGrowthOutside0X128 = feeGrowthGlobal0X128 - info.feeGrowthOutside0X128;
    info.feeGrowthOutside1X128 = feeGrowthGlobal1X128 - info.feeGrowthOutside1X128;
    return info.liquidityNet;
}

void ClmmPool::getFeeGrowthInside(int32_t tickLower, int32_t tickUpper, U256& fg0, U256& fg1) const {
    int32_t iLo = floor_div(tickLower, tickSpacing) + 4096;
    int32_t iHi = floor_div(tickUpper, tickSpacing) + 4096;
    const TickInfo& lo = ticks[iLo];
    const TickInfo& hi = ticks[iHi];

    U256 below0 = (slot0.tick >= tickLower) ? lo.feeGrowthOutside0X128 : (feeGrowthGlobal0X128 - lo.feeGrowthOutside0X128);
    U256 below1 = (slot0.tick >= tickLower) ? lo.feeGrowthOutside1X128 : (feeGrowthGlobal1X128 - lo.feeGrowthOutside1X128);
    U256 above0 = (slot0.tick < tickUpper)  ? hi.feeGrowthOutside0X128 : (feeGrowthGlobal0X128 - hi.feeGrowthOutside0X128);
    U256 above1 = (slot0.tick < tickUpper)  ? hi.feeGrowthOutside1X128 : (feeGrowthGlobal1X128 - hi.feeGrowthOutside1X128);

    fg0 = feeGrowthGlobal0X128 - below0 - above0;
    fg1 = feeGrowthGlobal1X128 - below1 - above1;
}

PositionInfo* ClmmPool::findOrCreatePosition(uint32_t owner, int32_t tickLower, int32_t tickUpper) {
    for (size_t i = 0; i < maxPositions; i++) {
        if (positions[i].inUse &&
            positions[i].key.owner == owner &&
            positions[i].key.tickLower == tickLower &&
            positions[i].key.tickUpper == tickUpper) {
            return &positions[i];
        }
    }
    for (size_t i = 0; i < maxPositions; i++) {
        if (!positions[i].inUse) {
            positions[i].inUse = true;
            positions[i].key = {owner, tickLower, tickUpper};
            return &positions[i];
        }
    }
    return &positions[0];
}

void ClmmPool::updatePosition(uint32_t owner, int32_t tickLower, int32_t tickUpper, int64_t liquidityDelta, uint64_t& amt0, uint64_t& amt1) {
    PositionInfo* pos = findOrCreatePosition(owner, tickLower, tickUpper);
    bool flipLo = false, flipHi = false;
    if (liquidityDelta != 0) {
        flipLo = updateTick(tickLower, slot0.tick, liquidityDelta, false);
        flipHi = updateTick(tickUpper, slot0.tick, liquidityDelta, true);
    }

    U256 fg0{}, fg1{};
    getFeeGrowthInside(tickLower, tickUpper, fg0, fg1);

    U256 q128 = U256::from_parts(0, 1ULL, 0ULL, 0ULL);
    U256 liqU = U256::from_u64(pos->liquidity);
    pos->tokensOwed0 += mulDiv(fg0 - pos->feeGrowthInside0LastX128, liqU, q128).low64();
    pos->tokensOwed1 += mulDiv(fg1 - pos->feeGrowthInside1LastX128, liqU, q128).low64();
    pos->feeGrowthInside0LastX128 = fg0;
    pos->feeGrowthInside1LastX128 = fg1;

    if (liquidityDelta >= 0) {
        pos->liquidity += (uint64_t)liquidityDelta;
    } else {
        uint64_t sub = (uint64_t)(-liquidityDelta);
        pos->liquidity = (pos->liquidity > sub) ? (pos->liquidity - sub) : 0;
    }

    if (flipLo) flipTick(tickLower);
    if (flipHi) flipTick(tickUpper);

    U256 sqrtLo = getSqrtRatioAtTick(tickLower);
    U256 sqrtHi = getSqrtRatioAtTick(tickUpper);
    uint64_t absLiq = (liquidityDelta >= 0) ? (uint64_t)liquidityDelta : (uint64_t)(-liquidityDelta);
    bool roundUp = (liquidityDelta >= 0);

    amt0 = 0;
    amt1 = 0;
    if (slot0.tick < tickLower) {
        amt0 = getAmount0Delta(sqrtLo, sqrtHi, absLiq, roundUp).low64();
    } else if (slot0.tick < tickUpper) {
        amt0 = getAmount0Delta(slot0.sqrtPriceX96, sqrtHi, absLiq, roundUp).low64();
        amt1 = getAmount1Delta(sqrtLo, slot0.sqrtPriceX96, absLiq, roundUp).low64();
        if (liquidityDelta >= 0) liquidity += absLiq;
        else liquidity = (liquidity > absLiq) ? (liquidity - absLiq) : 0;
    } else {
        amt1 = getAmount1Delta(sqrtLo, sqrtHi, absLiq, roundUp).low64();
    }

    if (liquidityDelta < 0) {
        pos->tokensOwed0 += amt0;
        pos->tokensOwed1 += amt1;
    }
}

void ClmmPool::mint(uint32_t owner, int32_t tickLower, int32_t tickUpper, uint64_t amount, uint64_t& out0, uint64_t& out1) {
    updatePosition(owner, tickLower, tickUpper, (int64_t)amount, out0, out1);
}

void ClmmPool::burn(uint32_t owner, int32_t tickLower, int32_t tickUpper, uint64_t amount, uint64_t& out0, uint64_t& out1) {
    updatePosition(owner, tickLower, tickUpper, -(int64_t)amount, out0, out1);
}

void ClmmPool::collect(uint32_t owner, int32_t tickLower, int32_t tickUpper, uint64_t& col0, uint64_t& col1) {
    PositionInfo* pos = findOrCreatePosition(owner, tickLower, tickUpper);
    col0 = pos->tokensOwed0;
    col1 = pos->tokensOwed1;
    pos->tokensOwed0 = 0;
    pos->tokensOwed1 = 0;
}

SwapReceipt ClmmPool::swap(bool zeroForOne, int64_t amountSpecified, const U256& sqrtPriceLimitX96) {
    SwapReceipt receipt{};
    bool exactInput = (amountSpecified > 0);
    int64_t amountSpecifiedRemaining = amountSpecified;
    int64_t amountCalculated = 0;

    U256 curSqrtP = slot0.sqrtPriceX96;
    int32_t curTick = slot0.tick;
    U256 fgGlobal = zeroForOne ? feeGrowthGlobal0X128 : feeGrowthGlobal1X128;
    uint64_t curLiq = liquidity;
    U256 q128 = U256::from_parts(0, 1ULL, 0ULL, 0ULL);

    while (amountSpecifiedRemaining != 0 && curSqrtP != sqrtPriceLimitX96 && receipt.steps < 128) {
        receipt.steps++;
        U256 sqrtPriceStart = curSqrtP;

        int32_t tickNext = 0;
        bool initialized = false;
        nextInitializedTickWithinOneWord(curTick, zeroForOne, tickNext, initialized);
        if (tickNext < POOL_TICK_MIN * tickSpacing) tickNext = POOL_TICK_MIN * tickSpacing;
        if (tickNext > POOL_TICK_MAX * tickSpacing) tickNext = POOL_TICK_MAX * tickSpacing;

        U256 sqrtPriceNext = getSqrtRatioAtTick(tickNext);
        bool hitLimit = zeroForOne ? (sqrtPriceNext < sqrtPriceLimitX96) : (sqrtPriceNext > sqrtPriceLimitX96);
        U256 stepTarget = hitLimit ? sqrtPriceLimitX96 : sqrtPriceNext;

        SwapStepResult step = computeSwapStep(curSqrtP, stepTarget, curLiq, amountSpecifiedRemaining, feePips);
        curSqrtP = step.sqrtRatioNextX96;

        if (exactInput) {
            int64_t used = (int64_t)(step.amountIn.low64() + step.feeAmount.low64());
            amountSpecifiedRemaining = (amountSpecifiedRemaining > used) ? (amountSpecifiedRemaining - used) : 0;
            amountCalculated -= (int64_t)step.amountOut.low64();
        } else {
            int64_t outUsed = (int64_t)step.amountOut.low64();
            amountSpecifiedRemaining += outUsed;
            if (amountSpecifiedRemaining > 0) amountSpecifiedRemaining = 0;
            amountCalculated += (int64_t)(step.amountIn.low64() + step.feeAmount.low64());
        }

        if (curLiq > 0) {
            fgGlobal = fgGlobal + mulDiv(step.feeAmount, q128, U256::from_u64(curLiq));
        }

        if (curSqrtP == sqrtPriceNext) {
            if (initialized) {
                int64_t liqNet = crossTick(tickNext);
                if (zeroForOne) liqNet = -liqNet;
                if (liqNet >= 0) curLiq += (uint64_t)liqNet;
                else {
                    uint64_t sub = (uint64_t)(-liqNet);
                    curLiq = (curLiq > sub) ? (curLiq - sub) : 0;
                }
                receipt.ticksCrossed++;
            }
            curTick = zeroForOne ? (tickNext - 1) : tickNext;
        } else if (curSqrtP != sqrtPriceStart) {
            curTick = getTickAtSqrtRatio(curSqrtP);
        }
    }

    slot0.sqrtPriceX96 = curSqrtP;
    slot0.tick = curTick;
    liquidity = curLiq;
    if (zeroForOne) feeGrowthGlobal0X128 = fgGlobal;
    else feeGrowthGlobal1X128 = fgGlobal;

    if (zeroForOne == exactInput) {
        receipt.amount0 = amountSpecified - amountSpecifiedRemaining;
        receipt.amount1 = amountCalculated;
    } else {
        receipt.amount0 = amountCalculated;
        receipt.amount1 = amountSpecified - amountSpecifiedRemaining;
    }
    receipt.finalSqrtPriceX96 = curSqrtP;
    receipt.finalTick = curTick;
    return receipt;
}
