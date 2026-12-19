#pragma once
#include <stdint.h>
#include <stddef.h>

/* Portable 256-bit and 512-bit unsigned fixed-point math (32-bit/64-bit limbs, zero libcalls) */
struct U256 {
    uint64_t w[4]; /* little-endian: w[0] is bits 0..63, w[3] is bits 192..255 */

    static constexpr U256 zero() { return {{0, 0, 0, 0}}; }
    static constexpr U256 from_u64(uint64_t v) { return {{v, 0, 0, 0}}; }
    static constexpr U256 from_parts(uint64_t w3, uint64_t w2, uint64_t w1, uint64_t w0) {
        return {{w0, w1, w2, w3}};
    }
    static constexpr U256 max_val() {
        return {{~0ULL, ~0ULL, ~0ULL, ~0ULL}};
    }

    bool is_zero() const { return (w[0] | w[1] | w[2] | w[3]) == 0; }
    uint64_t low64() const { return w[0]; }
    uint64_t hi64() const { return w[3]; }
};

inline int cmp256(const U256& a, const U256& b) {
    for (int i = 3; i >= 0; i--) {
        if (a.w[i] < b.w[i]) return -1;
        if (a.w[i] > b.w[i]) return 1;
    }
    return 0;
}

inline bool operator==(const U256& a, const U256& b) { return cmp256(a, b) == 0; }
inline bool operator!=(const U256& a, const U256& b) { return cmp256(a, b) != 0; }
inline bool operator<(const U256& a, const U256& b)  { return cmp256(a, b) < 0; }
inline bool operator<=(const U256& a, const U256& b) { return cmp256(a, b) <= 0; }
inline bool operator>(const U256& a, const U256& b)  { return cmp256(a, b) > 0; }
inline bool operator>=(const U256& a, const U256& b) { return cmp256(a, b) >= 0; }

inline U256 operator+(const U256& a, const U256& b) {
    U256 r{};
    uint64_t carry = 0;
    for (int i = 0; i < 4; i++) {
        uint64_t s1 = a.w[i] + b.w[i];
        uint64_t c1 = (s1 < a.w[i]) ? 1ULL : 0ULL;
        uint64_t s2 = s1 + carry;
        uint64_t c2 = (s2 < s1) ? 1ULL : 0ULL;
        r.w[i] = s2;
        carry = c1 + c2;
    }
    return r;
}

inline U256 operator-(const U256& a, const U256& b) {
    U256 r{};
    uint64_t borrow = 0;
    for (int i = 0; i < 4; i++) {
        uint64_t d1 = a.w[i] - b.w[i];
        uint64_t b1 = (a.w[i] < b.w[i]) ? 1ULL : 0ULL;
        uint64_t d2 = d1 - borrow;
        uint64_t b2 = (d1 < borrow) ? 1ULL : 0ULL;
        r.w[i] = d2;
        borrow = b1 + b2;
    }
    return r;
}

inline U256 shl256(const U256& a, unsigned shift) {
    if (shift == 0) return a;
    if (shift >= 256) return U256::zero();
    U256 r{};
    unsigned wshift = shift / 64u;
    unsigned bshift = shift % 64u;
    for (unsigned i = wshift; i < 4u; i++) {
        uint64_t v = a.w[i - wshift] << bshift;
        if (bshift != 0 && i > wshift) {
            v |= a.w[i - wshift - 1u] >> (64u - bshift);
        }
        r.w[i] = v;
    }
    return r;
}

inline U256 shr256(const U256& a, unsigned shift) {
    if (shift == 0) return a;
    if (shift >= 256) return U256::zero();
    U256 r{};
    unsigned wshift = shift / 64u;
    unsigned bshift = shift % 64u;
    for (unsigned i = 0; i + wshift < 4u; i++) {
        uint64_t v = a.w[i + wshift] >> bshift;
        if (bshift != 0 && i + wshift + 1u < 4u) {
            v |= a.w[i + wshift + 1u] << (64u - bshift);
        }
        r.w[i] = v;
    }
    return r;
}

inline void mul32_64(uint32_t a, uint32_t b, uint64_t& hi, uint64_t& lo) {
    uint64_t p = (uint64_t)a * (uint64_t)b;
    lo = p & 0xFFFFFFFFULL;
    hi = p >> 32;
}

inline void mul64_128(uint64_t a, uint64_t b, uint64_t& hi, uint64_t& lo) {
    uint64_t a0 = (uint32_t)a, a1 = a >> 32;
    uint64_t b0 = (uint32_t)b, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;

    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

/* Full 256x256 -> 512 bit multiplication (8 x 64-bit limbs) */
struct U512 {
    uint64_t w[8];
};

inline U512 mul512(const U256& a, const U256& b) {
    U512 r{};
    for (int i = 0; i < 4; i++) {
        uint64_t carry = 0;
        for (int j = 0; j < 4; j++) {
            uint64_t hi, lo;
            mul64_128(a.w[i], b.w[j], hi, lo);
            uint64_t sum = r.w[i + j] + lo;
            uint64_t c1 = (sum < r.w[i + j]) ? 1ULL : 0ULL;
            uint64_t sum2 = sum + carry;
            uint64_t c2 = (sum2 < sum) ? 1ULL : 0ULL;
            r.w[i + j] = sum2;
            carry = hi + c1 + c2;
        }
        r.w[i + 4] += carry;
    }
    return r;
}

inline U256 mul256(const U256& a, const U256& b) {
    U512 p = mul512(a, b);
    return {{p.w[0], p.w[1], p.w[2], p.w[3]}};
}

inline int bit_length_512(const U512& x) {
    for (int i = 7; i >= 0; i--) {
        if (x.w[i] != 0) {
            return i * 64 + (64 - __builtin_clzll(x.w[i]));
        }
    }
    return 0;
}

inline int bit_length_256(const U256& x) {
    for (int i = 3; i >= 0; i--) {
        if (x.w[i] != 0) {
            return i * 64 + (64 - __builtin_clzll(x.w[i]));
        }
    }
    return 0;
}

/* Exact 512 / 256 division via binary long division -> quotient + non-zero remainder flag */
inline void div512_by_256(const U512& num, const U256& den, U256& quot, bool& has_rem) {
    quot = U256::zero();
    has_rem = false;
    if (den.is_zero()) return;

    int nb = bit_length_512(num);
    if (nb == 0) return;

    U256 rem = U256::zero();
    bool rem_hi_bit = false; /* 257th bit of rem when shifting */

    for (int bit = nb - 1; bit >= 0; bit--) {
        /* rem = (rem << 1) | num_bit */
        rem_hi_bit = (rem.w[3] >> 63) != 0;
        rem.w[3] = (rem.w[3] << 1) | (rem.w[2] >> 63);
        rem.w[2] = (rem.w[2] << 1) | (rem.w[1] >> 63);
        rem.w[1] = (rem.w[1] << 1) | (rem.w[0] >> 63);
        rem.w[0] = (rem.w[0] << 1) | ((num.w[bit / 64] >> (bit % 64)) & 1ULL);

        if (rem_hi_bit || rem >= den) {
            rem = rem - den;
            if (bit < 256) {
                quot.w[bit / 64] |= (1ULL << (bit % 64));
            }
        }
    }
    has_rem = !rem.is_zero();
}

inline U256 mulDiv(const U256& a, const U256& b, const U256& denominator) {
    if (denominator.is_zero()) return U256::zero();
    U512 prod = mul512(a, b);
    U256 q{};
    bool has_rem = false;
    div512_by_256(prod, denominator, q, has_rem);
    return q;
}

inline U256 mulDivRoundingUp(const U256& a, const U256& b, const U256& denominator) {
    if (denominator.is_zero()) return U256::zero();
    U512 prod = mul512(a, b);
    U256 q{};
    bool has_rem = false;
    div512_by_256(prod, denominator, q, has_rem);
    if (has_rem) {
        q = q + U256::from_u64(1);
    }
    return q;
}

inline U256 divRoundingUp(const U256& a, const U256& b) {
    return mulDivRoundingUp(a, U256::from_u64(1), b);
}

inline U256 q96_one() {
    return U256::from_parts(0, 0, 1ULL << 32, 0); /* 1 << 96 */
}
