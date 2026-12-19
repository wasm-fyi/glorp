#include "sampler.hpp"
#include "fft_simd.hpp"
#include <string.h>
#include <wasm_simd128.h>

namespace falcon {

// Constant-time BaseSampler: draws z0 in {0..18} from half-Gaussian D^+_{Z, 0, sigma0}
static int base_sampler(FalconPrng *rng) {
    uint64_t u = prng_get_u64(rng);
    int z0 = 0;
    for (int i = 0; i < 18; i++) {
        z0 += (u < BASE_RCDT[i]) ? 1 : 0;
    }
    return z0;
}

// Compute floor((a * b) / 2^63) without 128-bit compiler-rt (__multi3)
static inline uint64_t mul64_shr63(uint64_t a, uint64_t b) {
    uint64_t a0 = a & 0xffffffffULL, a1 = a >> 32;
    uint64_t b0 = b & 0xffffffffULL, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (p01 & 0xffffffffULL) + (p10 & 0xffffffffULL);
    uint64_t lo = (p00 & 0xffffffffULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    return (hi << 1) | (lo >> 63);
}

// Constant-time degree-11 minimax polynomial approximation of 2^63 * ccs * exp(-x)
// for x in [0, ln(2)], matching NIST Falcon BerExp (Algorithm 17).
static uint64_t fpr_expm_p63(double x, double ccs) {
    static constexpr uint64_t C[13] = {
        0x00000004741183A3ULL,
        0x00000036548CFC06ULL,
        0x0000024FDCBF140AULL,
        0x0000171D939DE045ULL,
        0x0000D00CF58F6F84ULL,
        0x000680681CF796E3ULL,
        0x002D82D8305B0FEAULL,
        0x011111110E066FD0ULL,
        0x0555555555070F00ULL,
        0x155555555581FF00ULL,
        0x400000000002B400ULL,
        0x7FFFFFFFFFFF4800ULL,
        0x8000000000000000ULL
    };

    // Scale x in [0, ln(2)] to fixed-point [0, 2^63)
    uint64_t y = static_cast<uint64_t>(x * 9223372036854775808.0);
    uint64_t z = C[0];
    for (int i = 1; i <= 12; i++) {
        z = C[i] - mul64_shr63(z, y);
    }
    // Multiply by ccs in (0, 1] scaled by 2^63
    uint64_t ccs_fp = static_cast<uint64_t>(ccs * 9223372036854775808.0);
    return mul64_shr63(z, ccs_fp);
}

// Bernoulli(ccs * exp(-x)) trial for x >= 0, ccs in (0, 1]
static int ber_exp(FalconPrng *rng, double x, double ccs) {
    // Split x = s * ln(2) + r, with r in [0, ln(2))
    int s = static_cast<int>(x * INV_LOG2);
    double r = x - static_cast<double>(s) * LOG2_VAL;
    if (FALCON_UNLIKELY(r < 0.0)) {
        r = 0.0;
    }

    // Saturate shift s <= 63
    uint32_t sw = static_cast<uint32_t>(s);
    if (FALCON_UNLIKELY(sw >= 64u)) {
        return 0;
    }

    // Compute z = floor(2^63 * ccs * exp(-r)) >> sw, scaled to 64-bit threshold
    uint64_t z = fpr_expm_p63(r, ccs);
    // Double z into [0, 2^64) range via (2*z - 1) >> sw
    uint64_t thresh = (z == 0) ? 0ULL : (((z << 1) - 1ULL) >> sw);

    // Byte-by-byte / 64-bit Bernoulli comparison
    uint64_t w = prng_get_u64(rng);
    return (w < thresh) ? 1 : 0;
}

int64_t sampler_z(FalconPrng *rng, double mu, double isigma) {
    // Split mu = floor(mu) + r with r in [0, 1)
    int64_t fl = static_cast<int64_t>(mu);
    if (static_cast<double>(fl) > mu) fl--;
    double r = mu - static_cast<double>(fl);

    // dss = 1 / (2 * sigma^2) = 0.5 * isigma^2
    double dss = 0.5 * isigma * isigma;
    // ccs = sigma_min / sigma = isigma * SIGMA_MIN <= 1.0
    double ccs = isigma * SIGMA_MIN;
    if (FALCON_UNLIKELY(ccs > 1.0)) ccs = 1.0;

    for (;;) {
        int z0 = base_sampler(rng);
        int b = static_cast<int>(prng_get_u8(rng) & 1u);
        int z = b + ((b << 1) - 1) * z0;

        // x = (z - r)^2 / (2*sigma^2) - z0^2 / (2*sigma0^2)
        double dz = static_cast<double>(z) - r;
        double x = dz * dz * dss - static_cast<double>(z0 * z0) * INV_2SIGMA0_SQ;

        if (FALCON_LIKELY(ber_exp(rng, x, ccs))) {
            return fl + static_cast<int64_t>(z);
        }
    }
}

void ff_sampling_fft(
    FalconPrng *rng,
    double *z0, double *z1,
    const double *tree,
    const double *t0, const double *t1,
    int logn, double *tmp) {
    // Base case: logn == 2 (n = 4) down to logn == 0 (scalar leaf)
    if (FALCON_UNLIKELY(logn == 0)) {
        // Leaf stores sigma_leaf = sigma / sqrt(d); sampler_z expects isigma = 1 / sigma_leaf
        double isigma = 1.0 / tree[0];
        z0[0] = static_cast<double>(sampler_z(rng, t0[0], isigma));
        z1[0] = static_cast<double>(sampler_z(rng, t1[0], isigma));
        return;
    }

    size_t n = size_t(1) << logn;
    size_t hn = n >> 1;
    size_t child_sz = ffldl_tree_size(logn - 1);

    const double *l10 = tree;
    const double *tree0 = tree + n;
    const double *tree1 = tree0 + child_sz;

    // Workspace layout inside tmp:
    //   [0 .. hn-1]         : split target a0
    //   [hn .. 2*hn-1]      : split target a1
    //   [2*hn .. 3*hn-1]    : sampled child b0
    //   [3*hn .. 4*hn-1]    : sampled child b1
    //   [4*hn .. 5*hn-1]    : updated target tb0 (length n = 2*hn)
    //   [6*hn ..]           : recursive child workspace
    double *a0 = tmp;
    double *a1 = tmp + hn;
    double *b0 = tmp + 2 * hn;
    double *b1 = tmp + 3 * hn;
    double *tb0 = tmp + 4 * hn;
    double *next_tmp = tmp + 6 * hn;

    // 1. Sample z1 from right subtree (tree1) around t1
    poly_split_fft(a0, a1, t1, logn);
    ff_sampling_fft(rng, b0, b1, tree1, a0, a1, logn - 1, next_tmp);
    poly_merge_fft(z1, b0, b1, logn);

    // 2. Update target center for z0: tb0 = t0 + (t1 - z1) * l10
    //    Accelerated with Wasm 3.0 relaxed-simd FMA complex multiply-add!
    if (FALCON_LIKELY(hn >= 2)) {
        for (size_t i = 0; i < hn; i += 2) {
            v128_t dr = wasm_f64x2_sub(wasm_v128_load(t1 + i), wasm_v128_load(z1 + i));
            v128_t di = wasm_f64x2_sub(wasm_v128_load(t1 + i + hn), wasm_v128_load(z1 + i + hn));
            v128_t lr = wasm_v128_load(l10 + i);
            v128_t li = wasm_v128_load(l10 + i + hn);
            v128_t t0r = wasm_v128_load(t0 + i);
            v128_t t0i = wasm_v128_load(t0 + i + hn);

            // (dr + i*di)*(lr + i*li) + (t0r + i*t0i)
            v128_t pr = wasm_f64x2_relaxed_nmadd(di, li, wasm_f64x2_relaxed_madd(dr, lr, t0r));
            v128_t pi = wasm_f64x2_relaxed_madd(di, lr, wasm_f64x2_relaxed_madd(dr, li, t0i));

            wasm_v128_store(tb0 + i,      pr);
            wasm_v128_store(tb0 + i + hn, pi);
        }
    } else {
        // logn == 1 (hn == 1): complex scalar
        double dr = t1[0] - z1[0], di = t1[1] - z1[1];
        double lr = l10[0], li = l10[1];
        tb0[0] = t0[0] + (dr * lr - di * li);
        tb0[1] = t0[1] + (dr * li + di * lr);
    }

    // 3. Sample z0 from left subtree (tree0) around tb0
    poly_split_fft(a0, a1, tb0, logn);
    ff_sampling_fft(rng, b0, b1, tree0, a0, a1, logn - 1, next_tmp);
    poly_merge_fft(z0, b0, b1, logn);
}

} // namespace falcon
