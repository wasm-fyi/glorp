#include <wasm_simd128.h>

typedef struct {
    double re;
    double im;
} Complex64;

/* Complex row elimination: rowI[j] -= factor * rowK[j] for j in [startCol, n)
   Each Complex64 is a 16-byte (re, im) pair fitting directly in a 128-bit v128_t lane pair! */
void simd_cmat_elim_row(Complex64 *rowI, const Complex64 *rowK, Complex64 factor, int startCol, int n) {
    v128_t f_re = wasm_f64x2_splat(factor.re);
    v128_t f_im = wasm_f64x2_splat(factor.im);
    const v128_t sign_flip = wasm_f64x2_make(-1.0, 1.0);
    for (int j = startCol; j < n; j++) {
        v128_t b = wasm_v128_load(&rowK[j]);                 /* [b.re, b.im] */
        v128_t b_swap = wasm_i64x2_shuffle(b, b, 1, 0);      /* [b.im, b.re] */
        v128_t p1 = wasm_f64x2_mul(f_re, b);                 /* [a.re*b.re, a.re*b.im] */
        v128_t p2 = wasm_f64x2_mul(wasm_f64x2_mul(f_im, b_swap), sign_flip); /* [-a.im*b.im, a.im*b.re] */
        v128_t prod = wasm_f64x2_add(p1, p2);
        v128_t cur = wasm_v128_load(&rowI[j]);
        wasm_v128_store(&rowI[j], wasm_f64x2_sub(cur, prod));
    }
}

/* Complex dot product sum_{j=0..n-1} a[j] * b[j] using f64x2 SIMD lanes */
Complex64 simd_cdot(const Complex64 *a, const Complex64 *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    const v128_t sign_flip = wasm_f64x2_make(-1.0, 1.0);
    for (int j = 0; j < n; j++) {
        v128_t va = wasm_v128_load(&a[j]);
        v128_t vb = wasm_v128_load(&b[j]);
        v128_t vb_swap = wasm_i64x2_shuffle(vb, vb, 1, 0);
        v128_t a_re = wasm_i64x2_shuffle(va, va, 0, 0);
        v128_t a_im = wasm_i64x2_shuffle(va, va, 1, 1);
        v128_t p1 = wasm_f64x2_mul(a_re, vb);
        v128_t p2 = wasm_f64x2_mul(wasm_f64x2_mul(a_im, vb_swap), sign_flip);
        acc = wasm_f64x2_add(acc, wasm_f64x2_add(p1, p2));
    }
    Complex64 out;
    wasm_v128_store(&out, acc);
    return out;
}
