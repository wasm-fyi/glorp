#include <wasm_simd128.h>
#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"
#include "xxhash.h"

/* Pivots row `target` against normalized pivot row `piv_row`:
 *   target[c] -= factor * piv_row[c] for c in [0, cols)
 * Uses Wasm 3.0 relaxed-SIMD i64x2_relaxed_laneselect.
 */
void lemke_pivot_row_elim(double *target, const double *piv_row, int cols, double factor) {
    v128_t v_fac = wasm_f64x2_splat(factor);
    v128_t mask = wasm_i64x2_splat(-1LL);
    v128_t vzero = wasm_f64x2_splat(0.0);
    int c = 0;
    for (; c + 1 < cols; c += 2) {
        v128_t t = wasm_v128_load(&target[c]);
        v128_t p = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&piv_row[c]), vzero, mask);
        wasm_v128_store(&target[c], wasm_f64x2_sub(t, wasm_f64x2_mul(v_fac, p)));
    }
    if (c < cols) {
        target[c] -= factor * piv_row[c];
    }
}

uint64_t lemke_xxh64(const void *data, size_t len, uint64_t seed) {
    return XXH64(data, len, seed);
}

__attribute__((noreturn))
void lemke_trap(void) {
    __builtin_trap();
}
