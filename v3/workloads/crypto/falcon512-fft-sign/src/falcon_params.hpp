#ifndef FALCON_PARAMS_HPP
#define FALCON_PARAMS_HPP

#include <stddef.h>
#include <stdint.h>

// Branch prediction hints for clang/LLVM wasm32 backend
#define FALCON_LIKELY(x)   __builtin_expect(!!(x), 1)
#define FALCON_UNLIKELY(x) __builtin_expect(!!(x), 0)

namespace falcon {

// NIST Falcon-512 parameters
static constexpr int LOGN = 9;
static constexpr int N = 1 << LOGN;                  // 512
static constexpr int HN = N >> 1;                    // 256
static constexpr uint32_t Q = 12289;                 // Prime modulus q = 12289
static constexpr uint32_t PSI = 49;                  // Primitive 1024th root of unity mod q
static constexpr uint32_t INV_N = 12265;             // 512^-1 mod 12289

// Falcon-512 signature Euclidean norm bound: floor(beta^2) = 34034726
static constexpr uint64_t SIG_L2_BOUND = 34034726ULL;

// Falcon-512 Gaussian & Gram-Schmidt parameters
static constexpr double SIGMA = 165.7366171829776;
static constexpr double SIGMA_MIN = 1.2778336969128337;
static constexpr double SIGMA_MAX = 1.8205;          // BaseSampler sigma0
static constexpr double INV_2SIGMA0_SQ = 1.0 / (2.0 * SIGMA_MAX * SIGMA_MAX);
static constexpr double GS_NORM_BOUND_SQ = 1.17 * 1.17 * static_cast<double>(Q);
static constexpr double INV_LOG2 = 1.44269504088896340735992468100189214;
static constexpr double LOG2_VAL = 0.69314718055994530941723212145817657;

// Falcon-512 compressed signature size (header + 40-byte nonce + Golomb-Rice body)
static constexpr size_t NONCE_LEN = 40;
static constexpr size_t SIG_COMPRESSED_MAX = 666;

// Exact 64-bit reverse cumulative distribution table for BaseSampler (sigma0 = 1.8205)
static constexpr uint64_t BASE_RCDT[18] = {
    0xa3f7f42ed3ac3918ULL,
    0x54d32b181f3f7ddcULL,
    0x227dcdd0934829c2ULL,
    0x0ad1754377c7994bULL,
    0x0295846caef33f1fULL,
    0x00774ac754ed74bdULL,
    0x001024dd542b776bULL,
    0x0001a1ffdc65ad64ULL,
    0x00001f80d88a7b64ULL,
    0x000001c3fdb2040cULL,
    0x00000012cf24d032ULL,
    0x00000000949f8b09ULL,
    0x0000000003665daaULL,
    0x00000000000ebf6fULL,
    0x0000000000002f5dULL,
    0x0000000000000071ULL,
    0x0000000000000001ULL,
    0x0000000000000000ULL,
};

// Size of Falcon LDL* tree for degree 2^logn: (logn + 1) * 2^logn doubles
static inline constexpr size_t ffldl_tree_size(int logn) {
    return static_cast<size_t>(logn + 1) << logn;
}

// Secret key & public key structures
struct SecretKey {
    int8_t f[N];
    int8_t g[N];
    int8_t F[N];
    int8_t G[N];
    uint16_t h[N];          // Public key h = g * f^-1 mod q
    double b00[N];          // FFT(g)
    double b01[N];          // FFT(-f)
    double b10[N];          // FFT(G)
    double b11[N];          // FFT(-F)
    double tree[ffldl_tree_size(LOGN)]; // Depth-9 Falcon LDL* tree (5120 doubles)
};

} // namespace falcon

#endif // FALCON_PARAMS_HPP
