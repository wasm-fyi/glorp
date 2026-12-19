#ifndef GOLDILOCKS_HPP
#define GOLDILOCKS_HPP

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

namespace gl64 {

// Goldilocks prime: p = 2^64 - 2^32 + 1 = 0xFFFFFFFF00000001
static constexpr uint64_t MOD = 0xFFFFFFFF00000001ULL;
static constexpr uint32_t EPS = 0xFFFFFFFFu; // 2^32 - 1, so 2^64 == EPS (mod p)
// Primitive 2^32-th root of unity in Goldilocks field: g = 7, w32 = 7^((p-1)/2^32) mod p = 1753635133440165772ULL
static constexpr uint64_t ROOT_2_32 = 1753635133440165772ULL;
static constexpr uint64_t GEN = 7ULL;

// Split 4-element SoA 32-bit limb representation for 4-way SIMD batches:
// element i = (uint64_t(hi[i]) << 32) | uint64_t(lo[i])
struct alignas(16) Vec4Split {
    v128_t lo; // 4 x u32 low limbs
    v128_t hi; // 4 x u32 high limbs
};

// Scalar reference arithmetic for verification and twiddle generation
uint64_t add_mod(uint64_t a, uint64_t b);
uint64_t sub_mod(uint64_t a, uint64_t b);
uint64_t mul_mod(uint64_t a, uint64_t b);
uint64_t pow_mod(uint64_t base, uint64_t exp);
uint64_t inv_mod(uint64_t a);

// 4-way relaxed-simd split-limb Goldilocks operations
Vec4Split load_split4(const uint64_t *src);
void store_split4(uint64_t *dst, Vec4Split v);

Vec4Split canon_split4(Vec4Split v);
Vec4Split add_split4(Vec4Split a, Vec4Split b);
Vec4Split sub_split4(Vec4Split a, Vec4Split b);
Vec4Split mul_split4(Vec4Split a, Vec4Split b);

// 2-to-4-way radix-2 & radix-4 NTT butterfly passes using relaxed-simd + musttail
void ntt_forward(uint64_t *buf, size_t n);
void ntt_inverse(uint64_t *buf, size_t n);

// Poseidon2-style MDS + x^7 S-box sponge over Goldilocks state + BLAKE3 Merkle fold
uint64_t run_poseidon_and_merkle_suite(uint64_t seed);

} // namespace gl64

#endif // GOLDILOCKS_HPP
