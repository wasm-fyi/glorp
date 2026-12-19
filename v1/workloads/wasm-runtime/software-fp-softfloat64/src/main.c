#include "glorp_shim.h"
#include "softfloat64.h"

// Prevent compiler from folding hardware f64 ops at compile time
__attribute__((noinline)) static double hw_mul(double a, double b) { return a * b; }
__attribute__((noinline)) static double hw_div(double a, double b) { return a / b; }
__attribute__((noinline)) static double hw_sqrt(double a) {
    return __builtin_sqrt(a);
}

static uint64_t canonical_bits(uint64_t u) {
    return sf64_isnan_bits(u) ? SF64_QNAN : u;
}

static int bits_match(uint64_t soft, uint64_t hw) {
    if (sf64_isnan_bits(soft) && sf64_isnan_bits(hw)) return 1;
    return soft == hw;
}

static uint64_t xorshift64(uint64_t *s) {
    uint64_t x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    return x;
}

static uint64_t check_pair(uint64_t a_bits, uint64_t b_bits, uint64_t *hash) {
    double da = bits_to_f64(a_bits);
    double db = bits_to_f64(b_bits);

    uint64_t sm = sf64_mul(a_bits, b_bits);
    uint64_t hm = f64_to_bits(hw_mul(da, db));
    if (!bits_match(sm, hm)) return 0xDEAD0001ULL;

    uint64_t sd = sf64_div(a_bits, b_bits);
    uint64_t hd = f64_to_bits(hw_div(da, db));
    if (!bits_match(sd, hd)) return 0xDEAD0002ULL;

    uint64_t ss = sf64_sqrt(a_bits);
    uint64_t hs = f64_to_bits(hw_sqrt(da));
    if (!bits_match(ss, hs)) return 0xDEAD0003ULL;

    uint64_t h = *hash;
    h ^= canonical_bits(sm);
    h *= 1099511628211ULL;
    h ^= canonical_bits(sd);
    h *= 1099511628211ULL;
    h ^= canonical_bits(ss);
    h *= 1099511628211ULL;
    *hash = h;
    return 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    // Rich edge-case corpus: +/-0, +/-Inf, NaN, DBL_MIN, DBL_MAX, subnormals, tie boundaries
    static const uint64_t EDGE_CASES[] = {
        0x0000000000000000ULL, // +0.0
        0x8000000000000000ULL, // -0.0
        0x0000000000000001ULL, // smallest subnormal
        0x8000000000000001ULL, // -smallest subnormal
        0x000FFFFFFFFFFFFFULL, // largest subnormal
        0x0010000000000000ULL, // DBL_MIN (2^-1022)
        0x0010000000000001ULL, // DBL_MIN + eps
        0x3FE0000000000000ULL, // 0.5
        0x3FEFFFFFFFFFFFFFULL, // 1.0 - ulp
        0x3FF0000000000000ULL, // 1.0
        0x3FF0000000000001ULL, // 1.0 + ulp
        0x3FF8000000000000ULL, // 1.5
        0x4000000000000000ULL, // 2.0
        0x4008000000000000ULL, // 3.0
        0x4024000000000000ULL, // 10.0
        0x4330000000000000ULL, // 2^52
        0x7FEFFFFFFFFFFFFFULL, // DBL_MAX
        0xFFEFFFFFFFFFFFFFULL, // -DBL_MAX
        0x7FF0000000000000ULL, // +Inf
        0xFFF0000000000000ULL, // -Inf
        0x7FF8000000000000ULL, // qNaN
        0xC00921FB54442D18ULL, // -pi
        0x1FF0000000000001ULL, // deep small normal
        0x5FF0000000000001ULL, // deep large normal
    };
    const uint32_t N_EDGE = (uint32_t)(sizeof(EDGE_CASES) / sizeof(EDGE_CASES[0]));

    uint64_t h = 14695981039346656037ULL;

    // 1. Exhaustive N x N cross-check of all edge-case pairs
    for (uint32_t i = 0; i < N_EDGE; i++) {
        for (uint32_t j = 0; j < N_EDGE; j++) {
            uint64_t err = check_pair(EDGE_CASES[i], EDGE_CASES[j], &h);
            if (err != 0) return err | ((uint64_t)i << 24) | ((uint64_t)j << 16);
        }
    }

    // 2. Targeted subnormal * large-scale and subnormal / subnormal tests + RNE tie boundaries
    uint64_t rng = 0x243F6A8885A308D3ULL;
    for (uint32_t k = 0; k < 2000u; k++) {
        uint64_t a = xorshift64(&rng);
        uint64_t b = xorshift64(&rng);
        if ((k & 7u) == 0) {
            // Force subnormal operand A
            a = (a & 0x800FFFFFFFFFFFFFULL);
        } else if ((k & 7u) == 1) {
            // Force near-exponent-boundary values for overflow/underflow rounding
            uint64_t exp_a = (k & 8u) ? 0x7FDULL : 0x002ULL;
            uint64_t exp_b = (k & 8u) ? 0x400ULL : 0x3FDULL;
            a = (a & 0x800FFFFFFFFFFFFFULL) | (exp_a << 52);
            b = (b & 0x800FFFFFFFFFFFFFULL) | (exp_b << 52);
        }
        uint64_t err = check_pair(a, b, &h);
        if (err != 0) return err | ((uint64_t)k << 16);
    }

    return h;
}
