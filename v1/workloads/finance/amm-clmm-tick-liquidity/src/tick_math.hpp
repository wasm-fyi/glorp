#pragma once
#include "u256.hpp"

constexpr int32_t MIN_TICK = -887272;
constexpr int32_t MAX_TICK = 887272;

/* Exact Uniswap v3 TickMath & SqrtPriceMath */
U256 getSqrtRatioAtTick(int32_t tick);
int32_t getTickAtSqrtRatio(const U256& sqrtPriceX96);

U256 getAmount0Delta(const U256& sqrtRatioAX96, const U256& sqrtRatioBX96, uint64_t liquidity, bool roundUp);
U256 getAmount1Delta(const U256& sqrtRatioAX96, const U256& sqrtRatioBX96, uint64_t liquidity, bool roundUp);

U256 getNextSqrtPriceFromInput(const U256& sqrtPX96, uint64_t liquidity, const U256& amountIn, bool zeroForOne);
U256 getNextSqrtPriceFromOutput(const U256& sqrtPX96, uint64_t liquidity, const U256& amountOut, bool zeroForOne);

struct SwapStepResult {
    U256 sqrtRatioNextX96;
    U256 amountIn;
    U256 amountOut;
    U256 feeAmount;
};

SwapStepResult computeSwapStep(
    const U256& sqrtRatioCurrentX96,
    const U256& sqrtRatioTargetX96,
    uint64_t liquidity,
    int64_t amountRemaining,
    uint32_t feePips
);
