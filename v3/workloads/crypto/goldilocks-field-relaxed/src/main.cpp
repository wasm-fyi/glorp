#include "goldilocks.hpp"
#include "glorp_shim.h"
#include "blake3.h"
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

namespace {

bool verify_simd_against_scalar(uint64_t &rng) {
    static const uint64_t edge[8] = {
        0ULL,
        1ULL,
        gl64::MOD - 1ULL,
        gl64::MOD - 2ULL,
        0xFFFFFFFFULL,
        0x100000000ULL,
        0xFFFFFFFEFFFFFFFFULL,
        0x8000000000000001ULL,
    };

    uint64_t a[4], b[4], out_add[4], out_sub[4], out_mul[4];
    for (int round = 0; round < 32; round++) {
        for (int i = 0; i < 4; i++) {
            if (round == 0) {
                a[i] = edge[i];
                b[i] = edge[i + 4];
            } else if (round == 1) {
                a[i] = edge[(i + 3) & 7];
                b[i] = edge[(i * 3 + 1) & 7];
            } else {
                a[i] = glorp_splitmix64(&rng) % gl64::MOD;
                b[i] = glorp_splitmix64(&rng) % gl64::MOD;
            }
        }
        gl64::Vec4Split va = gl64::load_split4(a);
        gl64::Vec4Split vb = gl64::load_split4(b);
        gl64::store_split4(out_add, gl64::add_split4(va, vb));
        gl64::store_split4(out_sub, gl64::sub_split4(va, vb));
        gl64::store_split4(out_mul, gl64::mul_split4(va, vb));

        for (int i = 0; i < 4; i++) {
            if (out_add[i] != gl64::add_mod(a[i], b[i])) return false;
            if (out_sub[i] != gl64::sub_mod(a[i], b[i])) return false;
            if (out_mul[i] != gl64::mul_mod(a[i], b[i])) return false;
        }
    }
    return true;
}

uint64_t run_ntt_convolution_suite(uint64_t &rng) {
    constexpr size_t N = 512;
    uint64_t *a = static_cast<uint64_t *>(glorp_calloc(N, sizeof(uint64_t)));
    uint64_t *b = static_cast<uint64_t *>(glorp_calloc(N, sizeof(uint64_t)));
    uint64_t *a_orig = static_cast<uint64_t *>(glorp_calloc(N, sizeof(uint64_t)));
    uint64_t *b_orig = static_cast<uint64_t *>(glorp_calloc(N, sizeof(uint64_t)));

    // Degree < 256 polynomials so cyclic convolution == linear convolution
    for (size_t i = 0; i < N / 2; i++) {
        a[i] = glorp_splitmix64(&rng) % gl64::MOD;
        b[i] = glorp_splitmix64(&rng) % gl64::MOD;
    }
    memcpy(a_orig, a, N * sizeof(uint64_t));
    memcpy(b_orig, b, N * sizeof(uint64_t));

    gl64::ntt_forward(a, N);
    gl64::ntt_forward(b, N);

    for (size_t i = 0; i < N; i += 4) {
        gl64::Vec4Split va = gl64::load_split4(a + i);
        gl64::Vec4Split vb = gl64::load_split4(b + i);
        gl64::store_split4(a + i, gl64::mul_split4(va, vb));
    }

    gl64::ntt_inverse(a, N);

    // Spot-check exact schoolbook coefficients at 16 indices
    for (size_t idx = 0; idx < N; idx += 33) {
        uint64_t exact = 0;
        for (size_t j = 0; j <= idx && j < N / 2; j++) {
            size_t k = idx - j;
            if (k < N / 2) {
                exact = gl64::add_mod(exact, gl64::mul_mod(a_orig[j], b_orig[k]));
            }
        }
        if (a[idx] != exact) {
            return 0xDEAD0001ULL ^ idx;
        }
    }

    blake3_hasher hasher;
    blake3_hasher_init(&hasher);
    blake3_hasher_update(&hasher, a, N * sizeof(uint64_t));
    uint8_t digest[32];
    blake3_hasher_finalize(&hasher, digest, 32);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_bytes(h, digest, 32);
    return h;
}

} // namespace

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x64912345ABCDEF01ULL;

    if (!verify_simd_against_scalar(rng)) {
        return 0xBAD00001ULL;
    }

    uint64_t acc = glorp_fnv1a64_init();
    for (int round = 0; round < 6; round++) {
        uint64_t conv_h = run_ntt_convolution_suite(rng);
        acc = glorp_fnv1a64_u64(acc, conv_h);
    }

    uint64_t pos_h = gl64::run_poseidon_and_merkle_suite(rng);
    acc = glorp_fnv1a64_u64(acc, pos_h);
    return acc;
}
