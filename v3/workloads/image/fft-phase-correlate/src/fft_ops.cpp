#include "phase_corr.hpp"
#include <math.h>
#include <stdlib.h>
#include <wasm_simd128.h>

void apply_hanning_2d(const float *src, kiss_fft_cpx *dst, int w, int h) {
    float *wx = (float *)malloc((size_t)w * sizeof(float));
    float *wy = (float *)malloc((size_t)h * sizeof(float));
    for (int x = 0; x < w; x++) {
        wx[x] = 0.5f * (1.0f - cosf(2.0f * (float)M_PI * (float)x / (float)(w - 1)));
    }
    for (int y = 0; y < h; y++) {
        wy[y] = 0.5f * (1.0f - cosf(2.0f * (float)M_PI * (float)y / (float)(h - 1)));
    }

    for (int y = 0; y < h; y++) {
        v128_t vwy = wasm_f32x4_splat(wy[y]);
        const float *srow = &src[(size_t)y * (size_t)w];
        kiss_fft_cpx *drow = &dst[(size_t)y * (size_t)w];
        int x = 0;
        for (; x + 4 <= w; x += 4) {
            v128_t vwx = wasm_v128_load(&wx[x]);
            v128_t vs = wasm_v128_load(&srow[x]);
            v128_t wval = wasm_f32x4_mul(vwy, vwx);
            v128_t prod = wasm_f32x4_mul(vs, wval);
            float tmp[4];
            wasm_v128_store(tmp, prod);
            for (int k = 0; k < 4; k++) {
                drow[x + k].r = tmp[k];
                drow[x + k].i = 0.0f;
            }
        }
        for (; x < w; x++) {
            drow[x].r = srow[x] * wx[x] * wy[y];
            drow[x].i = 0.0f;
        }
    }

    free(wx);
    free(wy);
}

void compute_fft2d(kiss_fft_cfg cfg_x, kiss_fft_cfg cfg_y, const kiss_fft_cpx *in, kiss_fft_cpx *out, int w, int h) {
    kiss_fft_cpx *tmp = (kiss_fft_cpx *)malloc((size_t)w * (size_t)h * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *col_in = (kiss_fft_cpx *)malloc((size_t)h * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *col_out = (kiss_fft_cpx *)malloc((size_t)h * sizeof(kiss_fft_cpx));

    for (int y = 0; y < h; y++) {
        kiss_fft(cfg_x, &in[(size_t)y * (size_t)w], &tmp[(size_t)y * (size_t)w]);
    }
    for (int x = 0; x < w; x++) {
        for (int y = 0; y < h; y++) col_in[y] = tmp[(size_t)y * (size_t)w + (size_t)x];
        kiss_fft(cfg_y, col_in, col_out);
        for (int y = 0; y < h; y++) out[(size_t)y * (size_t)w + (size_t)x] = col_out[y];
    }

    free(col_out);
    free(col_in);
    free(tmp);
}

void normalized_cross_power_simd(const kiss_fft_cpx *f1, const kiss_fft_cpx *f2, kiss_fft_cpx *r_out, size_t n) {
    v128_t v_eps = wasm_f32x4_splat(1e-9f);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        float ar[4], ai[4], br[4], bi[4];
        for (int k = 0; k < 4; k++) {
            ar[k] = f1[i + (size_t)k].r;
            ai[k] = f1[i + (size_t)k].i;
            br[k] = f2[i + (size_t)k].r;
            bi[k] = f2[i + (size_t)k].i;
        }
        v128_t var = wasm_v128_load(ar);
        v128_t vai = wasm_v128_load(ai);
        v128_t vbr = wasm_v128_load(br);
        v128_t vbi = wasm_v128_load(bi);

        /* F1 * conj(F2): re = ar*br + ai*bi, im = ai*br - ar*bi */
        v128_t cr = wasm_f32x4_relaxed_madd(vai, vbi, wasm_f32x4_mul(var, vbr));
        v128_t ci = wasm_f32x4_relaxed_nmadd(var, vbi, wasm_f32x4_mul(vai, vbr));

        v128_t mag2 = wasm_f32x4_relaxed_madd(ci, ci, wasm_f32x4_mul(cr, cr));
        v128_t mag = wasm_f32x4_add(wasm_f32x4_sqrt(mag2), v_eps);
        v128_t nr = wasm_f32x4_div(cr, mag);
        v128_t ni = wasm_f32x4_div(ci, mag);

        float or_f[4], oi_f[4];
        wasm_v128_store(or_f, nr);
        wasm_v128_store(oi_f, ni);
        for (int k = 0; k < 4; k++) {
            r_out[i + (size_t)k].r = or_f[k];
            r_out[i + (size_t)k].i = oi_f[k];
        }
    }
    for (; i < n; i++) {
        float cr = f1[i].r * f2[i].r + f1[i].i * f2[i].i;
        float ci = f1[i].i * f2[i].r - f1[i].r * f2[i].i;
        float mag = sqrtf(cr * cr + ci * ci) + 1e-9f;
        r_out[i].r = cr / mag;
        r_out[i].i = ci / mag;
    }
}

static inline float subpixel_parabolic(float vm, float v0, float vp) {
    float denom = 2.0f * (vm - 2.0f * v0 + vp);
    if (fabsf(denom) < 1e-7f) return 0.0f;
    float d = (vm - vp) / denom;
    if (d > 0.5f) d = 0.5f;
    if (d < -0.5f) d = -0.5f;
    return d;
}

PhaseShiftResult phase_correlate_2d(kiss_fft_cfg fwd, kiss_fft_cfg inv, const float *img1, const float *img2, int w, int h) {
    size_t n = (size_t)w * (size_t)h;
    kiss_fft_cpx *in1  = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *in2  = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *f1   = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *f2   = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *rspec = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));
    kiss_fft_cpx *corr = (kiss_fft_cpx *)malloc(n * sizeof(kiss_fft_cpx));

    apply_hanning_2d(img1, in1, w, h);
    apply_hanning_2d(img2, in2, w, h);

    compute_fft2d(fwd, fwd, in1, f1, w, h);
    compute_fft2d(fwd, fwd, in2, f2, w, h);
    normalized_cross_power_simd(f1, f2, rspec, n);
    compute_fft2d(inv, inv, rspec, corr, w, h);

    /* Find correlation peak & compute mean/std for PSR */
    float inv_n = 1.0f / (float)n;
    int px = 0, py = 0;
    float best_v = -1e30f;
    double sum = 0.0, sum2 = 0.0;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            float v = corr[(size_t)y * (size_t)w + (size_t)x].r * inv_n;
            sum += (double)v;
            sum2 += (double)v * (double)v;
            if (v > best_v) {
                best_v = v;
                px = x;
                py = y;
            }
        }
    }

    double mean = sum * (double)inv_n;
    double var = sum2 * (double)inv_n - mean * mean;
    float std_dev = (var > 1e-12) ? (float)sqrt(var) : 1e-6f;
    float psr = (best_v - (float)mean) / std_dev;

    int xm = (px - 1 + w) % w;
    int xp = (px + 1) % w;
    int ym = (py - 1 + h) % h;
    int yp = (py + 1) % h;

    float vxm = corr[(size_t)py * (size_t)w + (size_t)xm].r * inv_n;
    float vxp = corr[(size_t)py * (size_t)w + (size_t)xp].r * inv_n;
    float vym = corr[(size_t)ym * (size_t)w + (size_t)px].r * inv_n;
    float vyp = corr[(size_t)yp * (size_t)w + (size_t)px].r * inv_n;

    float dx = (float)px + subpixel_parabolic(vxm, best_v, vxp);
    float dy = (float)py + subpixel_parabolic(vym, best_v, vyp);
    if (dx > (float)(w / 2)) dx -= (float)w;
    if (dy > (float)(h / 2)) dy -= (float)h;

    free(in1); free(in2); free(f1); free(f2); free(rspec); free(corr);

    return { dx, dy, best_v, psr };
}
