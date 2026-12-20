#pragma once
#include "u256.hpp"
#include "tick_math.hpp"

constexpr int32_t POOL_TICK_MIN = -4096;
constexpr int32_t POOL_TICK_MAX = 4095;
constexpr size_t  POOL_TICK_SLOTS = 8192;
constexpr size_t  BITMAP_WORDS = 32; /* 8192 / 256 = 32 words of 256 bits */

struct Word256 {
    uint64_t limbs[4];
};

struct TickInfo {
    uint64_t liquidityGross;
    int64_t  liquidityNet;
    U256     feeGrowthOutside0X128;
    U256     feeGrowthOutside1X128;
    bool     initialized;
};

struct PositionKey {
    uint32_t owner;
    int32_t  tickLower;
    int32_t  tickUpper;
};

struct PositionInfo {
    PositionKey key;
    uint64_t    liquidity;
    U256        feeGrowthInside0LastX128;
    U256        feeGrowthInside1LastX128;
    uint64_t    tokensOwed0;
    uint64_t    tokensOwed1;
    bool        inUse;
};

struct Slot0 {
    U256    sqrtPriceX96;
    int32_t tick;
};

struct SwapReceipt {
    int64_t  amount0;
    int64_t  amount1;
    uint32_t ticksCrossed;
    uint32_t steps;
    U256     finalSqrtPriceX96;
    int32_t  finalTick;
};

class ClmmPool {
public:
    Slot0    slot0{};
    uint64_t liquidity = 0;
    uint32_t feePips = 3000;
    int32_t  tickSpacing = 60;
    U256     feeGrowthGlobal0X128 = U256::zero();
    U256     feeGrowthGlobal1X128 = U256::zero();

    TickInfo*     ticks = nullptr;
    Word256       bitmap[BITMAP_WORDS]{};
    PositionInfo* positions = nullptr;
    size_t        maxPositions = 64;

    void init(int32_t spacing, uint32_t fee, const U256& initialSqrtPrice);
    void mint(uint32_t owner, int32_t tickLower, int32_t tickUpper, uint64_t amount, uint64_t& out0, uint64_t& out1);
    void burn(uint32_t owner, int32_t tickLower, int32_t tickUpper, uint64_t amount, uint64_t& out0, uint64_t& out1);
    void collect(uint32_t owner, int32_t tickLower, int32_t tickUpper, uint64_t& col0, uint64_t& col1);
    SwapReceipt swap(bool zeroForOne, int64_t amountSpecified, const U256& sqrtPriceLimitX96);

private:
    void flipTick(int32_t tick);
    void nextInitializedTickWithinOneWord(int32_t tick, bool lte, int32_t& nextTick, bool& initialized) const;
    bool updateTick(int32_t tick, int32_t tickCurrent, int64_t liquidityDelta, bool upper);
    int64_t crossTick(int32_t tick);
    void getFeeGrowthInside(int32_t tickLower, int32_t tickUpper, U256& fg0, U256& fg1) const;
    PositionInfo* findOrCreatePosition(uint32_t owner, int32_t tickLower, int32_t tickUpper);
    void updatePosition(uint32_t owner, int32_t tickLower, int32_t tickUpper, int64_t liquidityDelta, uint64_t& amt0, uint64_t& amt1);
};
