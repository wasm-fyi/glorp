module knownbits;

extern(C) @nogc nothrow:

struct KnownBits {
    ulong zero; // bit i == 1 => bit i of value is definitely 0
    ulong one;  // bit i == 1 => bit i of value is definitely 1
}

KnownBits kbUnknown() {
    return KnownBits(0UL, 0UL);
}

KnownBits kbConst(ulong c) {
    return KnownBits(~c, c);
}

bool kbIsConstant(KnownBits k) {
    return (k.zero | k.one) == ~0UL;
}

bool kbHasConflict(KnownBits k) {
    return (k.zero & k.one) != 0UL;
}

KnownBits kbAnd(KnownBits a, KnownBits b) {
    return KnownBits(a.zero | b.zero, a.one & b.one);
}

KnownBits kbOr(KnownBits a, KnownBits b) {
    return KnownBits(a.zero & b.zero, a.one | b.one);
}

KnownBits kbXor(KnownBits a, KnownBits b) {
    ulong z = (a.zero & b.zero) | (a.one & b.one);
    ulong o = (a.zero & b.one) | (a.one & b.zero);
    return KnownBits(z, o);
}

KnownBits kbNot(KnownBits a) {
    return KnownBits(a.one, a.zero);
}

/// Exact KnownBits transfer for addition/subtraction via carry bounds:
/// min(A) = A.one, max(A) = ~A.zero
/// Bits that agree between (minA + minB + carryIn) and (maxA + maxB + carryIn)
/// are known if no carry uncertainty crossed them (LLVM computeForAddSub).
KnownBits kbAddSub(bool isAdd, KnownBits lhs, KnownBits rhs, bool carryZero) {
    ulong lhsMin = lhs.one;
    ulong lhsMax = ~lhs.zero;
    ulong rhsMin = rhs.one;
    ulong rhsMax = ~rhs.zero;

    ulong possibleSumZero;
    ulong possibleSumOne;
    if (isAdd) {
        possibleSumZero = lhsMax + rhsMax + (carryZero ? 0UL : 1UL);
        possibleSumOne = lhsMin + rhsMin;
    } else {
        possibleSumZero = lhsMax - rhsMin;
        possibleSumOne = lhsMin - rhsMax - (carryZero ? 0UL : 1UL);
    }

    // Carry-affected bits: bits where any uncertainty in operand bits could change carry
    ulong rhsMinEff = isAdd ? rhsMin : ~rhsMax;
    ulong rhsMaxEff = isAdd ? rhsMax : ~rhsMin;
    ulong x = (lhsMin ^ rhsMinEff) ^ possibleSumOne;
    ulong y = (lhsMax ^ rhsMaxEff) ^ possibleSumZero;
    ulong carryKnownZero = ~(x | y); // wait: standard LLVM formula:
    // Actually standard LLVM formula:
    // SumMax = lhsMax + rhsMax; SumMin = lhsMin + rhsMin;
    // KnownZero = ~(SumMax | SumMin) ... no, bits that didn't flip across min..max:
    // KnownBitsFromCarry = ~(possibleSumZero ^ possibleSumOne) & ~(lhsUnknown | rhsUnknown) ...
    // Let's use the exact bit-by-bit sound carry propagation (64 iterations -> exact and guaranteed sound!):
    KnownBits res = KnownBits(0UL, 0UL);
    ulong carryCan0 = 1UL;
    ulong carryCan1 = carryZero ? 0UL : 1UL;
    if (!isAdd) {
        // lhs - rhs = lhs + (~rhs) + 1
        rhs = kbNot(rhs);
        carryCan0 = carryZero ? 0UL : 1UL;
        carryCan1 = 1UL;
    }
    for (uint i = 0; i < 64; i++) {
        ulong bit = 1UL << i;
        ulong a0 = ((lhs.zero & bit) != 0 || (lhs.one & bit) == 0) ? 1UL : 0UL;
        ulong a1 = ((lhs.one & bit) != 0 || (lhs.zero & bit) == 0) ? 1UL : 0UL;
        ulong b0 = ((rhs.zero & bit) != 0 || (rhs.one & bit) == 0) ? 1UL : 0UL;
        ulong b1 = ((rhs.one & bit) != 0 || (rhs.zero & bit) == 0) ? 1UL : 0UL;

        uint canOut0 = 0;
        uint canOut1 = 0;
        ulong nextC0 = 0;
        ulong nextC1 = 0;

        for (uint av = 0; av <= 1; av++) {
            if ((av == 0 && a0 == 0) || (av == 1 && a1 == 0)) continue;
            for (uint bv = 0; bv <= 1; bv++) {
                if ((bv == 0 && b0 == 0) || (bv == 1 && b1 == 0)) continue;
                for (uint cv = 0; cv <= 1; cv++) {
                    if ((cv == 0 && carryCan0 == 0) || (cv == 1 && carryCan1 == 0)) continue;
                    uint s = av + bv + cv;
                    if ((s & 1) == 0) canOut0 = 1; else canOut1 = 1;
                    if (s >= 2) nextC1 = 1; else nextC0 = 1;
                }
            }
        }
        if (canOut0 != 0 && canOut1 == 0) res.zero |= bit;
        if (canOut1 != 0 && canOut0 == 0) res.one |= bit;
        carryCan0 = nextC0;
        carryCan1 = nextC1;
    }
    return res;
}

KnownBits kbShl(KnownBits a, uint amt) {
    if (amt >= 64) return kbConst(0UL);
    if (amt == 0) return a;
    ulong lowMask = (1UL << amt) - 1UL;
    return KnownBits((a.zero << amt) | lowMask, a.one << amt);
}

KnownBits kbLShr(KnownBits a, uint amt) {
    if (amt >= 64) return kbConst(0UL);
    if (amt == 0) return a;
    ulong highMask = ~((~0UL) >> amt);
    return KnownBits((a.zero >> amt) | highMask, a.one >> amt);
}

KnownBits kbAShr(KnownBits a, uint amt) {
    if (amt >= 64) amt = 63;
    if (amt == 0) return a;
    ulong highMask = ~((~0UL) >> amt);
    ulong z = a.zero >> amt;
    ulong o = a.one >> amt;
    if ((a.zero & (1UL << 63)) != 0) {
        z |= highMask;
    } else if ((a.one & (1UL << 63)) != 0) {
        o |= highMask;
    }
    return KnownBits(z, o);
}

KnownBits kbSext(KnownBits a, uint srcBits) {
    ulong signBit = 1UL << (srcBits - 1);
    ulong lowMask = (srcBits == 64) ? ~0UL : ((1UL << srcBits) - 1UL);
    ulong highMask = ~lowMask;
    ulong z = a.zero & lowMask;
    ulong o = a.one & lowMask;
    if ((a.zero & signBit) != 0) {
        z |= highMask;
    } else if ((a.one & signBit) != 0) {
        o |= highMask;
    }
    return KnownBits(z, o);
}

KnownBits kbTrunc(KnownBits a, uint dstBits) {
    ulong lowMask = (dstBits == 64) ? ~0UL : ((1UL << dstBits) - 1UL);
    return KnownBits((a.zero & lowMask) | ~lowMask, a.one & lowMask);
}

KnownBits kbJoin(KnownBits a, KnownBits b) {
    return KnownBits(a.zero & b.zero, a.one & b.one);
}
