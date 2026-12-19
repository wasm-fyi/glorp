#include "softfloat64.h"

static inline int clz64(uint64_t x) {
    if (x == 0) return 64;
    return __builtin_clzll(x);
}

static inline uint64_t pack_f64(uint8_t sign, uint64_t exp, uint64_t frac) {
    return ((uint64_t)sign << 63) | (exp << 52) | frac;
}

static inline uint64_t shift_right_jam64(uint64_t a, int32_t dist) {
    if (dist <= 0) return a;
    if (dist >= 64) return (a != 0) ? 1ULL : 0ULL;
    uint64_t shifted = a >> dist;
    uint64_t lost = a & ((1ULL << dist) - 1ULL);
    return shifted | (lost != 0 ? 1ULL : 0ULL);
}

static void mul64_to_128(uint64_t a, uint64_t b, uint64_t *out_hi, uint64_t *out_lo) {
    uint64_t a_lo = (uint32_t)a;
    uint64_t a_hi = a >> 32;
    uint64_t b_lo = (uint32_t)b;
    uint64_t b_hi = b >> 32;

    uint64_t p0 = a_lo * b_lo;
    uint64_t p1 = a_lo * b_hi;
    uint64_t p2 = a_hi * b_lo;
    uint64_t p3 = a_hi * b_hi;

    uint64_t mid = (p0 >> 32) + (uint32_t)p1 + (uint32_t)p2;
    *out_lo = (p0 & 0xFFFFFFFFULL) | (mid << 32);
    *out_hi = p3 + (p1 >> 32) + (p2 >> 32) + (mid >> 32);
}

static UnpackedF64 unpack_f64(uint64_t u) {
    UnpackedF64 r;
    r.sign = (uint8_t)(u >> 63);
    uint64_t raw_exp = (u >> 52) & 0x7FFULL;
    uint64_t frac = u & 0x000FFFFFFFFFFFFFULL;
    r.is_zero = 0;
    r.is_inf = 0;
    r.is_nan = 0;

    if (raw_exp == 0x7FFULL) {
        if (frac == 0) {
            r.is_inf = 1;
        } else {
            r.is_nan = 1;
        }
        r.exp = 0x7FF;
        r.sig = frac;
        return r;
    }

    if (raw_exp == 0) {
        if (frac == 0) {
            r.is_zero = 1;
            r.exp = 0;
            r.sig = 0;
            return r;
        }
        // Normalize subnormal so bit 52 is set
        int shift = clz64(frac) - 11;
        r.sig = frac << shift;
        r.exp = 1 - shift;
        return r;
    }

    r.exp = (int32_t)raw_exp;
    r.sig = frac | (1ULL << 52);
    return r;
}

// Expects sig normalized with implicit bit at bit 62 (value in [2^62, 2^63)).
static uint64_t round_pack_f64(uint8_t sign, int32_t exp, uint64_t sig) {
    if (sig == 0) return pack_f64(sign, 0, 0);

    // Check subnormal range before rounding
    if (exp <= 0) {
        int32_t shift = 1 - exp;
        sig = shift_right_jam64(sig, shift);
        exp = 0;
    }

    uint64_t round_bits = sig & 0x3FFULL;
    if (round_bits > 0x200ULL || (round_bits == 0x200ULL && (sig & 0x400ULL) != 0)) {
        sig += 0x400ULL;
    }

    uint64_t sig53 = sig >> 10;
    if (sig53 == 0) {
        return pack_f64(sign, 0, 0);
    }

    if (exp == 0) {
        // Subnormal (or rounded up to smallest normal 2^-1022 where bit 52 == 1)
        return ((uint64_t)sign << 63) + sig53;
    }

    // Normal: implicit bit 52 is added into exp - 1 so rounding overflow carries into exp!
    int32_t eff_exp = exp - 1;
    uint64_t res = ((uint64_t)sign << 63) + ((uint64_t)eff_exp << 52) + sig53;
    // Check overflow to Infinity
    uint64_t out_exp = (res >> 52) & 0x7FFULL;
    if (eff_exp >= 0x7FE && (out_exp >= 0x7FFULL || eff_exp > 0x7FE)) {
        return pack_f64(sign, 0x7FFULL, 0);
    }
    return res;
}

uint64_t sf64_mul(uint64_t a, uint64_t b) {
    UnpackedF64 ua = unpack_f64(a);
    UnpackedF64 ub = unpack_f64(b);
    uint8_t zsign = ua.sign ^ ub.sign;

    if (ua.is_nan || ub.is_nan) return SF64_QNAN;
    if (ua.is_inf) {
        if (ub.is_zero) return SF64_QNAN;
        return pack_f64(zsign, 0x7FFULL, 0);
    }
    if (ub.is_inf) {
        if (ua.is_zero) return SF64_QNAN;
        return pack_f64(zsign, 0x7FFULL, 0);
    }
    if (ua.is_zero || ub.is_zero) {
        return pack_f64(zsign, 0, 0);
    }

    int32_t zexp = ua.exp + ub.exp - 1023;
    uint64_t hi = 0, lo = 0;
    mul64_to_128(ua.sig, ub.sig, &hi, &lo);
    // Product is in [2^104, 2^106), so hi has bit 40 or 41 set (104 - 64 = 40).
    // Align bit 104/105 to bit 62 of zsig:
    // If hi >= (1ULL << 41): shift (hi:lo) right by 43 -> bit 105 lands at bit 62.
    // Else: shift (hi:lo) right by 42 -> bit 104 lands at bit 62.
    uint64_t zsig;
    if (hi >= (1ULL << 41)) {
        zexp++;
        uint64_t sticky = ((hi & ((1ULL << 43) - 1ULL)) != 0 || lo != 0) ? 1ULL : 0ULL;
        zsig = (hi << 21) | (lo >> 43) | sticky;
        // Wait: (hi << 21) puts bit 41 of hi (bit 105) at bit 62!
        // Bits 42..0 of hi are NOT shifted away — oops! Let's fix:
        // Total 128-bit right shift by 43 = (hi << (64 - 43)) | (lo >> 43) = (hi << 21) | (lo >> 43).
        // The lost bits are ONLY the bottom 43 bits of lo!
        // Recompute cleanly:
        sticky = ((lo & ((1ULL << 43) - 1ULL)) != 0) ? 1ULL : 0ULL;
        zsig = (hi << 21) | (lo >> 43) | sticky;
    } else {
        uint64_t sticky = ((lo & ((1ULL << 42) - 1ULL)) != 0) ? 1ULL : 0ULL;
        zsig = (hi << 22) | (lo >> 42) | sticky;
    }

    if (zexp >= 0x7FF) return pack_f64(zsign, 0x7FFULL, 0);
    return round_pack_f64(zsign, zexp, zsig);
}

uint64_t sf64_div(uint64_t a, uint64_t b) {
    UnpackedF64 ua = unpack_f64(a);
    UnpackedF64 ub = unpack_f64(b);
    uint8_t zsign = ua.sign ^ ub.sign;

    if (ua.is_nan || ub.is_nan) return SF64_QNAN;
    if (ua.is_inf) {
        if (ub.is_inf) return SF64_QNAN;
        return pack_f64(zsign, 0x7FFULL, 0);
    }
    if (ub.is_inf) {
        return pack_f64(zsign, 0, 0);
    }
    if (ub.is_zero) {
        if (ua.is_zero) return SF64_QNAN;
        return pack_f64(zsign, 0x7FFULL, 0);
    }
    if (ua.is_zero) {
        return pack_f64(zsign, 0, 0);
    }

    int32_t zexp = ua.exp - ub.exp + 1023;
    uint64_t rem = ua.sig;
    uint64_t div = ub.sig;
    if (rem < div) {
        rem <<= 1;
        zexp--;
    }

    uint64_t q = 0;
    for (int i = 62; i >= 0; i--) {
        if (rem >= div) {
            rem -= div;
            q |= (1ULL << i);
        }
        rem <<= 1;
    }
    if (rem != 0) q |= 1ULL;

    if (zexp >= 0x7FF) return pack_f64(zsign, 0x7FFULL, 0);
    return round_pack_f64(zsign, zexp, q);
}

uint64_t sf64_sqrt(uint64_t a) {
    UnpackedF64 ua = unpack_f64(a);
    if (ua.is_nan) return SF64_QNAN;
    if (ua.is_zero) return pack_f64(ua.sign, 0, 0);
    if (ua.sign) return SF64_QNAN; // negative non-zero -> NaN
    if (ua.is_inf) return pack_f64(0, 0x7FFULL, 0);

    int32_t exp = ua.exp;
    uint64_t sig = ua.sig;
    // Unbiased exponent is (exp - 1023); we need (exp - 1023) to be even, i.e., exp odd
    if ((exp & 1) == 0) {
        sig <<= 1;
        exp--;
    }
    int32_t zexp = ((exp - 1023) >> 1) + 1023;

    // sig is in [2^52, 2^54). Compute 56-bit integer sqrt of (sig << 58) -> q in [2^55, 2^56).
    // Feed 2 bits per step for 56 steps starting from bits 53..52 of sig.
    uint64_t rem = 0;
    uint64_t q = 0;
    for (int step = 0; step < 56; step++) {
        uint64_t pair = 0;
        if (step < 27) {
            int shift = 52 - step * 2;
            pair = (sig >> shift) & 3ULL;
        }
        rem = (rem << 2) | pair;
        uint64_t trial = (q << 2) | 1ULL;
        q <<= 1;
        if (rem >= trial) {
            rem -= trial;
            q |= 1ULL;
        }
    }

    uint64_t zsig = (q << 7) | (rem != 0 ? 1ULL : 0ULL);
    return round_pack_f64(0, zexp, zsig);
}
