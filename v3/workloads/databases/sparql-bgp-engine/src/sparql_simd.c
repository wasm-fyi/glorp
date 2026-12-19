/*
 * Wasm 3.0 Relaxed-SIMD & Tail-Call Kernels for SPARQL BGP Engine.
 */
#include <stdint.h>
#include <wasm_simd128.h>

typedef struct {
  uint64_t k0;
  uint64_t k1;
  uint64_t k2;
} RdfTriple;

/*
 * Vectorized 4-way integer FILTER [lo..hi] evaluation using Wasm 3.0
 * i32x4.relaxed_laneselect. Returns 4-bit mask.
 */
uint32_t sparql_filter_range_4(const int32_t *vals4, int32_t lo, int32_t hi) {
  v128_t v = wasm_v128_load(vals4);
  v128_t v_lo = wasm_i32x4_splat(lo);
  v128_t v_hi = wasm_i32x4_splat(hi);
  v128_t zeros = wasm_i32x4_splat(0);
  v128_t ones = wasm_i32x4_splat(1);

  v128_t m_ge = wasm_i32x4_ge(v, v_lo);
  v128_t m_le = wasm_i32x4_le(v, v_hi);
  v128_t m_both = wasm_i32x4_relaxed_laneselect(m_le, zeros, m_ge);
  v128_t bits = wasm_i32x4_relaxed_laneselect(ones, zeros, m_both);

  int32_t out[4];
  wasm_v128_store(out, bits);
  return (uint32_t)((out[0] & 1) | ((out[1] & 1) << 1) | ((out[2] & 1) << 2) | ((out[3] & 1) << 3));
}

/*
 * Vectorized 16-byte RDF term prefix hash mixer using i8x16.relaxed_swizzle
 * and i32x4.relaxed_dot_i8x16_i7x16_add_s (deterministic operands).
 */
uint32_t sparql_term_sig16(const uint8_t *bytes16) {
  v128_t v = wasm_v128_load(bytes16);
  v128_t perm = wasm_i8x16_const(2, 9, 5, 14, 0, 11, 7, 13, 4, 15, 1, 8, 6, 12, 3, 10);
  v128_t sw = wasm_i8x16_relaxed_swizzle(v, perm);
  v128_t w = wasm_i8x16_const(13, 29, 43, 67, 17, 37, 59, 89, 19, 41, 71, 103, 23, 53, 83, 127);
  v128_t seed = wasm_i32x4_const(0x9E3779B9, 0x85EBCA77, 0xC2B2AE3D, 0x27D4EB2F);
  v128_t dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sw, w, seed);
  uint32_t lanes[4];
  wasm_v128_store(lanes, dot);
  return lanes[0] ^ (lanes[1] * 0x9E3779B1U) ^ (lanes[2] * 0x85EBCA77U) ^ (lanes[3] * 0xC2B2AE3DU);
}

static inline int cmp_triple_prefix(const RdfTriple *t, uint64_t k0, uint64_t k1, int match_k1) {
  if (t->k0 < k0) return -1;
  if (t->k0 > k0) return 1;
  if (!match_k1) return 0;
  if (t->k1 < k1) return -1;
  if (t->k1 > k1) return 1;
  return 0;
}

/*
 * Tail-recursive lower-bound binary search over sorted RDF permutation index
 * (exercises Wasm 3.0 return_call).
 */
int32_t sparql_lower_bound_tail(
    const RdfTriple *arr,
    int32_t lo,
    int32_t hi,
    uint64_t k0,
    uint64_t k1,
    int32_t match_k1) {
  if (lo >= hi) return lo;
  int32_t mid = lo + ((hi - lo) >> 1);
  if (cmp_triple_prefix(&arr[mid], k0, k1, match_k1) < 0) {
    __attribute__((musttail)) return sparql_lower_bound_tail(arr, mid + 1, hi, k0, k1, match_k1);
  }
  __attribute__((musttail)) return sparql_lower_bound_tail(arr, lo, mid, k0, k1, match_k1);
}

int32_t sparql_upper_bound_tail(
    const RdfTriple *arr,
    int32_t lo,
    int32_t hi,
    uint64_t k0,
    uint64_t k1,
    int32_t match_k1) {
  if (lo >= hi) return lo;
  int32_t mid = lo + ((hi - lo) >> 1);
  if (cmp_triple_prefix(&arr[mid], k0, k1, match_k1) <= 0) {
    __attribute__((musttail)) return sparql_upper_bound_tail(arr, mid + 1, hi, k0, k1, match_k1);
  }
  __attribute__((musttail)) return sparql_upper_bound_tail(arr, lo, mid, k0, k1, match_k1);
}
