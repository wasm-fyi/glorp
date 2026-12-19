#include "glorp_shim.h"
#include "bitonic_simd.hpp"
#include "radix_sort.hpp"
#include "xxhash.h"
#include <string.h>

static bool verify_sorted_and_multiset(
    const int32_t *sorted,
    const int32_t *orig,
    size_t n
) {
    uint64_t sum_s = 0, sum_o = 0;
    uint32_t xor_s = 0, xor_o = 0;
    for (size_t i = 0; i < n; i++) {
        if (i > 0 && sorted[i - 1] > sorted[i]) return false;
        sum_s += (uint64_t)(uint32_t)sorted[i];
        sum_o += (uint64_t)(uint32_t)orig[i];
        xor_s ^= (uint32_t)sorted[i];
        xor_o ^= (uint32_t)orig[i];
    }
    return sum_s == sum_o && xor_s == xor_o;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const size_t N = 16384u;
    int32_t *orig    = (int32_t *)glorp_malloc(N * sizeof(int32_t));
    int32_t *work_a  = (int32_t *)glorp_malloc(N * sizeof(int32_t));
    int32_t *work_b  = (int32_t *)glorp_malloc(N * sizeof(int32_t));
    int32_t *scratch = (int32_t *)glorp_malloc(N * sizeof(int32_t));
    int16_t *raw16   = (int16_t *)glorp_malloc(N * sizeof(int16_t));
    if (!orig || !work_a || !work_b || !scratch || !raw16) return 0xdead0001ULL;

    uint64_t rng = 0x5241444958344C4EULL;
    uint64_t acc = glorp_fnv1a64_init();

    /* Dataset 1: Uniform full-range signed int32 */
    for (size_t i = 0; i < N; i++) {
        orig[i] = (int32_t)(uint32_t)glorp_splitmix64(&rng);
    }
    memcpy(work_a, orig, N * sizeof(int32_t));
    memcpy(work_b, orig, N * sizeof(int32_t));

    /* Cross-verify SIMD128 bitonic sort vs 4-bit LSD radix sort on 256-element tile */
    simd_bitonic_sort_array(work_a, 256u);
    radix_sort_4bit_lsd_i32(work_b, scratch, 256u);
    if (memcmp(work_a, work_b, 256u * sizeof(int32_t)) != 0) return 0xdead0002ULL;

    /* Full 16K SIMD128 bitonic sort + radix sort agreement */
    memcpy(work_a, orig, N * sizeof(int32_t));
    memcpy(work_b, orig, N * sizeof(int32_t));
    simd_bitonic_sort_array(work_a, N);
    radix_sort_4bit_lsd_i32(work_b, scratch, N);
    if (!verify_sorted_and_multiset(work_a, orig, N)) return 0xdead0003ULL;
    if (memcmp(work_a, work_b, N * sizeof(int32_t)) != 0) return 0xdead0004ULL;
    acc = glorp_fnv1a64_u64(acc, XXH64(work_b, N * sizeof(int32_t), 1ULL));

    /* Dataset 2: Sign-extended int16 sensor values with heavy duplicates & negatives */
    for (size_t i = 0; i < N; i++) {
        raw16[i] = (int16_t)(glorp_splitmix64(&rng) % 5000ULL) - 2500;
    }
    signext_unpack_i16_to_i32_simd(raw16, orig, N);
    memcpy(work_b, orig, N * sizeof(int32_t));
    radix_sort_4bit_lsd_i32(work_b, scratch, N);
    if (!verify_sorted_and_multiset(work_b, orig, N)) return 0xdead0005ULL;
    acc = glorp_fnv1a64_u64(acc, XXH64(work_b, N * sizeof(int32_t), 2ULL));

    /* Dataset 3: Reverse-ordered with localized perturbations */
    for (size_t i = 0; i < N; i++) {
        orig[i] = (int32_t)(N - i) * 13 - 90000;
    }
    for (size_t i = 0; i < 256; i++) {
        size_t idx = (size_t)(glorp_splitmix64(&rng) % N);
        orig[idx] ^= (int32_t)(glorp_splitmix64(&rng) & 0xFFFFULL);
    }
    memcpy(work_a, orig, N * sizeof(int32_t));
    simd_bitonic_sort_array(work_a, N);
    if (!verify_sorted_and_multiset(work_a, orig, N)) return 0xdead0006ULL;
    acc = glorp_fnv1a64_u64(acc, XXH64(work_a, N * sizeof(int32_t), 3ULL));

    return acc;
}
