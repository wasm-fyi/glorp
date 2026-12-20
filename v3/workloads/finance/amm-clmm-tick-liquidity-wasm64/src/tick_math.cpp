#include "tick_math.hpp"

namespace {

constexpr U256 MIN_SQRT_RATIO = U256::from_parts(0, 0, 0, 4295128739ULL);
constexpr U256 MAX_SQRT_RATIO = U256::from_parts(
    0x00000000ffffffffULL, 0xfd097b3e00000000ULL, 0x0000000000000000ULL, 0x0000000000000001ULL
);

inline U256 mulShift128(const U256& ratio, uint64_t hi, uint64_t lo) {
    U256 factor = U256::from_parts(0, 0, hi, lo);
    U512 p = mul512(ratio, factor);
    /* Right shift 512-bit product by 128 bits = take words [2..5] */
    return U256::from_parts(p.w[5], p.w[4], p.w[3], p.w[2]);
}

} // namespace

U256 getSqrtRatioAtTick(int32_t tick) {
    uint32_t absTick = tick < 0 ? (uint32_t)(-tick) : (uint32_t)tick;
    if (absTick > (uint32_t)MAX_TICK) absTick = (uint32_t)MAX_TICK;

    U256 ratio = (absTick & 0x1u)
        ? U256::from_parts(0, 0, 0xfffcb933bd6fad37ULL, 0xaa2d162d1a594001ULL)
        : U256::from_parts(0, 1ULL, 0ULL, 0ULL); /* 1 << 128 */

    static constexpr uint64_t MAGIC_HI[19] = {
        0xfff97272373d4000ULL, 0xfff2e50f5f656932ULL, 0xffe5caca7e10e4e6ULL, 0xffcb9843d60f6159ULL,
        0xff973b41fa98c081ULL, 0xff2ea16466c96a38ULL, 0xfe5dee046a99a2a8ULL, 0xfcbe86c7900a88aeULL,
        0xf987a7253ac41317ULL, 0xf3392b0822b70005ULL, 0xe7159475a2c29b74ULL, 0xd097f3bdfd2022b8ULL,
        0xa9f746462d870fdfULL, 0x70d869a156d2a1b8ULL, 0x31be135f97d08fd9ULL, 0x09aa508b5b7a84e1ULL,
        0x005d6af8dedb8119ULL, 0x00002216e584f5faULL, 0x00000000048a1703ULL
    };
    static constexpr uint64_t MAGIC_LO[19] = {
        0x0000000000000000ULL, 0xef1e4c7647330000ULL, 0xfa1a0831f6d00000ULL, 0x24c686e5e07c0000ULL,
        0x66256520e3ff0000ULL, 0x15b43c1b79840000ULL, 0x5112845723c50000ULL, 0xfc6f872607170000ULL,
        0x6f651b4597780000ULL, 0x9406b7b59e640000ULL, 0xb7439f14b3400000ULL, 0xa2283394c30a0000ULL,
        0x6414c3fa1e400000ULL, 0xb906474c97a00000ULL, 0x7f62c72a4f000000ULL, 0x6b60d6709b000000ULL,
        0x667f3d53d8000000ULL, 0x91292fa9d0000000ULL, 0x91f099e300000000ULL
    };

    for (int bit = 1; bit <= 19; bit++) {
        if (absTick & (1u << bit)) {
            ratio = mulShift128(ratio, MAGIC_HI[bit - 1], MAGIC_LO[bit - 1]);
        }
    }

    if (tick > 0) {
        /* ratio = U256::max / ratio */
        U512 num{};
        num.w[0] = ~0ULL; num.w[1] = ~0ULL; num.w[2] = ~0ULL; num.w[3] = ~0ULL;
        bool rem = false;
        U256 inv{};
        div512_by_256(num, ratio, inv, rem);
        ratio = inv;
    }

    /* Convert Q128 -> Q96 with round-up if low 32 bits != 0 */
    U256 res = shr256(ratio, 32);
    if ((ratio.w[0] & 0xFFFFFFFFULL) != 0) {
        res = res + U256::from_u64(1);
    }
    return res;
}

int32_t getTickAtSqrtRatio(const U256& sqrtPriceX96) {
    if (sqrtPriceX96 < MIN_SQRT_RATIO) return MIN_TICK;
    if (sqrtPriceX96 >= MAX_SQRT_RATIO) return MAX_TICK;
    /* Binary search over [MIN_TICK, MAX_TICK] for exact inverse */
    int32_t lo = MIN_TICK;
    int32_t hi = MAX_TICK;
    while (lo < hi) {
        int32_t mid = lo + (hi - lo + 1) / 2;
        U256 sp = getSqrtRatioAtTick(mid);
        if (sp <= sqrtPriceX96) {
            lo = mid;
        } else {
            hi = mid - 1;
        }
    }
    return lo;
}

U256 getAmount0Delta(const U256& sqrtRatioAX96, const U256& sqrtRatioBX96, uint64_t liquidity, bool roundUp) {
    U256 a = sqrtRatioAX96, b = sqrtRatioBX96;
    if (a > b) { U256 t = a; a = b; b = t; }
    if (a.is_zero()) return U256::zero();

    U256 num1 = shl256(U256::from_u64(liquidity), 96);
    U256 num2 = b - a;
    if (roundUp) {
        U256 step1 = mulDivRoundingUp(num1, num2, b);
        return divRoundingUp(step1, a);
    } else {
        U256 step1 = mulDiv(num1, num2, b);
        U512 p{};
        p.w[0] = step1.w[0]; p.w[1] = step1.w[1]; p.w[2] = step1.w[2]; p.w[3] = step1.w[3];
        U256 q{};
        bool rem = false;
        div512_by_256(p, a, q, rem);
        return q;
    }
}

U256 getAmount1Delta(const U256& sqrtRatioAX96, const U256& sqrtRatioBX96, uint64_t liquidity, bool roundUp) {
    U256 a = sqrtRatioAX96, b = sqrtRatioBX96;
    if (a > b) { U256 t = a; a = b; b = t; }
    U256 diff = b - a;
    U256 liq = U256::from_u64(liquidity);
    U256 q96 = q96_one();
    return roundUp ? mulDivRoundingUp(liq, diff, q96) : mulDiv(liq, diff, q96);
}

static U256 getNextSqrtPriceFromAmount0RoundingUp(const U256& sqrtPX96, uint64_t liquidity, const U256& amount, bool add) {
    if (amount.is_zero()) return sqrtPX96;
    U256 num1 = shl256(U256::from_u64(liquidity), 96);
    U256 product = mul256(amount, sqrtPX96);
    if (add) {
        U256 denom = num1 + product;
        if (denom >= num1) {
            return mulDivRoundingUp(num1, sqrtPX96, denom);
        }
        return divRoundingUp(num1, mulDiv(num1, U256::from_u64(1), sqrtPX96) + amount);
    } else {
        U256 denom = num1 - product;
        return mulDivRoundingUp(num1, sqrtPX96, denom);
    }
}

static U256 getNextSqrtPriceFromAmount1RoundingDown(const U256& sqrtPX96, uint64_t liquidity, const U256& amount, bool add) {
    U256 liq = U256::from_u64(liquidity);
    U256 q96 = q96_one();
    if (add) {
        U256 quotient = mulDiv(amount, q96, liq);
        return sqrtPX96 + quotient;
    } else {
        U256 quotient = mulDivRoundingUp(amount, q96, liq);
        return (sqrtPX96 > quotient) ? (sqrtPX96 - quotient) : MIN_SQRT_RATIO;
    }
}

U256 getNextSqrtPriceFromInput(const U256& sqrtPX96, uint64_t liquidity, const U256& amountIn, bool zeroForOne) {
    return zeroForOne
        ? getNextSqrtPriceFromAmount0RoundingUp(sqrtPX96, liquidity, amountIn, true)
        : getNextSqrtPriceFromAmount1RoundingDown(sqrtPX96, liquidity, amountIn, true);
}

U256 getNextSqrtPriceFromOutput(const U256& sqrtPX96, uint64_t liquidity, const U256& amountOut, bool zeroForOne) {
    return zeroForOne
        ? getNextSqrtPriceFromAmount1RoundingDown(sqrtPX96, liquidity, amountOut, false)
        : getNextSqrtPriceFromAmount0RoundingUp(sqrtPX96, liquidity, amountOut, false);
}

SwapStepResult computeSwapStep(
    const U256& sqrtRatioCurrentX96,
    const U256& sqrtRatioTargetX96,
    uint64_t liquidity,
    int64_t amountRemaining,
    uint32_t feePips
) {
    SwapStepResult res{};
    bool zeroForOne = (sqrtRatioCurrentX96 >= sqrtRatioTargetX96);
    bool exactIn = (amountRemaining >= 0);
    U256 rem = U256::from_u64(exactIn ? (uint64_t)amountRemaining : (uint64_t)(-amountRemaining));
    U256 oneE6 = U256::from_u64(1000000ULL);
    U256 feeComp = U256::from_u64(1000000ULL - feePips);

    if (exactIn) {
        U256 amountRemainingLessFee = mulDiv(rem, feeComp, oneE6);
        res.amountIn = zeroForOne
            ? getAmount0Delta(sqrtRatioTargetX96, sqrtRatioCurrentX96, liquidity, true)
            : getAmount1Delta(sqrtRatioCurrentX96, sqrtRatioTargetX96, liquidity, true);

        if (amountRemainingLessFee >= res.amountIn) {
            res.sqrtRatioNextX96 = sqrtRatioTargetX96;
        } else {
            res.sqrtRatioNextX96 = getNextSqrtPriceFromInput(sqrtRatioCurrentX96, liquidity, amountRemainingLessFee, zeroForOne);
        }
    } else {
        res.amountOut = zeroForOne
            ? getAmount1Delta(sqrtRatioTargetX96, sqrtRatioCurrentX96, liquidity, false)
            : getAmount0Delta(sqrtRatioCurrentX96, sqrtRatioTargetX96, liquidity, false);
        if (rem >= res.amountOut) {
            res.sqrtRatioNextX96 = sqrtRatioTargetX96;
        } else {
            res.sqrtRatioNextX96 = getNextSqrtPriceFromOutput(sqrtRatioCurrentX96, liquidity, rem, zeroForOne);
        }
    }

    bool maxReached = (res.sqrtRatioNextX96 == sqrtRatioTargetX96);

    if (zeroForOne) {
        if (!maxReached || !exactIn) {
            res.amountIn = getAmount0Delta(res.sqrtRatioNextX96, sqrtRatioCurrentX96, liquidity, true);
        }
        if (!maxReached || exactIn) {
            res.amountOut = getAmount1Delta(res.sqrtRatioNextX96, sqrtRatioCurrentX96, liquidity, false);
        }
    } else {
        if (!maxReached || !exactIn) {
            res.amountIn = getAmount1Delta(sqrtRatioCurrentX96, res.sqrtRatioNextX96, liquidity, true);
        }
        if (!maxReached || exactIn) {
            res.amountOut = getAmount0Delta(sqrtRatioCurrentX96, res.sqrtRatioNextX96, liquidity, false);
        }
    }

    if (!exactIn && res.amountOut > rem) {
        res.amountOut = rem;
    }

    if (exactIn && !maxReached) {
        res.feeAmount = (rem >= res.amountIn) ? (rem - res.amountIn) : U256::zero();
    } else {
        res.feeAmount = mulDivRoundingUp(res.amountIn, U256::from_u64(feePips), feeComp);
    }
    return res;
}
