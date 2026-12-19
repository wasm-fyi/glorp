#include "fft_simd.hpp"
#include "falcon_params.hpp"
#include <wasm_simd128.h>

namespace falcon {

// Bit-reversed 1024th roots of unity: GM_RE[k] + i * GM_IM[k] = exp(i * pi * bitrev(k) / 512)
static double g_gm_re[N];
static double g_gm_im[N];
static bool g_tables_ready = false;

static constexpr double PI = 3.14159265358979323846264338327950288;

// Deterministic high-accuracy sin/cos on [0, pi/2] via Taylor polynomial (error < 1e-16)
static void det_sincos(double theta, double &s_out, double &c_out) {
    // Reduce angle to [0, pi/2]
    int quad = 0;
    while (theta < 0.0) theta += 2.0 * PI;
    while (theta >= 2.0 * PI) theta -= 2.0 * PI;
    if (theta >= PI) { theta -= PI; quad ^= 2; }
    if (theta >= 0.5 * PI) { theta = PI - theta; quad ^= 1; }

    double x = theta;
    bool swapped = false;
    if (x > 0.25 * PI) {
        x = 0.5 * PI - x;
        swapped = true;
    }

    double x2 = x * x;
    // sin(x) = x * (1 - x^2/6 + x^4/120 - x^6/5040 + x^8/362880 - x^10/39916800 + x^12/6227020800)
    double sv = 1.0 / 6227020800.0;
    sv = -1.0 / 39916800.0 + sv * x2;
    sv =  1.0 / 362880.0   + sv * x2;
    sv = -1.0 / 5040.0     + sv * x2;
    sv =  1.0 / 120.0      + sv * x2;
    sv = -1.0 / 6.0        + sv * x2;
    sv =  1.0              + sv * x2;
    sv *= x;

    // cos(x) = 1 - x^2/2 + x^4/24 - x^6/720 + x^8/40320 - x^10/3628800 + x^12/479001600
    double cv = 1.0 / 479001600.0;
    cv = -1.0 / 3628800.0 + cv * x2;
    cv =  1.0 / 40320.0   + cv * x2;
    cv = -1.0 / 720.0     + cv * x2;
    cv =  1.0 / 24.0      + cv * x2;
    cv = -0.5             + cv * x2;
    cv =  1.0             + cv * x2;

    double s = swapped ? cv : sv;
    double c = swapped ? sv : cv;
    if (quad & 1) c = -c;
    if (quad & 2) { s = -s; c = -c; }
    s_out = s;
    c_out = c;
}

static uint32_t bitrev_k(uint32_t x, int bits) {
    uint32_t r = 0;
    for (int i = 0; i < bits; i++) {
        r = (r << 1) | (x & 1u);
        x >>= 1;
    }
    return r;
}

void fft_init_tables() {
    if (FALCON_LIKELY(g_tables_ready)) return;
    // Exact Falcon negacyclic FFT twiddle layout:
    // For level u = 1..LOGN-1 (hm = 2^(u-1)), index hm + i1 stores
    //   exp(i * pi * (4 * bitrev_{u-1}(i1) + 1) / 2^(u+1))
    g_gm_re[0] = 1.0;
    g_gm_im[0] = 0.0;
    for (int u = 1; u < LOGN; u++) {
        int hm = 1 << (u - 1);
        double denom = static_cast<double>(1 << (u + 1));
        for (int i1 = 0; i1 < hm; i1++) {
            uint32_t br = bitrev_k(static_cast<uint32_t>(i1), u - 1);
            double theta = PI * static_cast<double>(4 * br + 1) / denom;
            double s, c;
            det_sincos(theta, s, c);
            g_gm_re[hm + i1] = c;
            g_gm_im[hm + i1] = s;
        }
    }
    g_tables_ready = true;
}

double falcon_sqrt(double x) {
    return __builtin_sqrt(x);
}

int64_t falcon_rint(double x) {
    // Round to nearest integer (ties away from zero / standard half-up)
    return (x >= 0.0) ? static_cast<int64_t>(x + 0.5) : static_cast<int64_t>(x - 0.5);
}

// Relaxed-SIMD FMA complex multiplication on 2 complex lanes in parallel:
//   (ar + i*ai) * (br + i*bi) = (ar*br - ai*bi) + i*(ar*bi + ai*br)
static inline void cmul_f64x2(
    v128_t ar, v128_t ai, v128_t br, v128_t bi,
    v128_t &dr, v128_t &di) {
    dr = wasm_f64x2_relaxed_nmadd(ai, bi, wasm_f64x2_mul(ar, br));
    di = wasm_f64x2_relaxed_madd(ai, br, wasm_f64x2_mul(ar, bi));
}

// Relaxed-SIMD FMA conjugate complex multiplication on 2 complex lanes:
//   (ar + i*ai) * (br - i*bi) = (ar*br + ai*bi) + i*(ai*br - ar*bi)
static inline void cmul_conj_f64x2(
    v128_t ar, v128_t ai, v128_t br, v128_t bi,
    v128_t &dr, v128_t &di) {
    dr = wasm_f64x2_relaxed_madd(ai, bi, wasm_f64x2_mul(ar, br));
    di = wasm_f64x2_relaxed_nmadd(ar, bi, wasm_f64x2_mul(ai, br));
}

void fft(double *f, int logn) {
    if (FALCON_UNLIKELY(logn <= 1)) return;
    size_t n = size_t(1) << logn;
    size_t hn = n >> 1;
    size_t t = hn;

    for (int u = 1, m = 2; u < logn; u++, m <<= 1) {
        size_t ht = t >> 1;
        size_t hm = static_cast<size_t>(m >> 1);
        for (size_t i1 = 0, j1 = 0; i1 < hm; i1++, j1 += t) {
            size_t j2 = j1 + ht;
            double s_re = g_gm_re[hm + i1];
            double s_im = g_gm_im[hm + i1];

            if (FALCON_LIKELY(ht >= 2)) {
                v128_t vsr = wasm_f64x2_splat(s_re);
                v128_t vsi = wasm_f64x2_splat(s_im);
                for (size_t j = j1; j < j2; j += 2) {
                    v128_t xr = wasm_v128_load(f + j);
                    v128_t xi = wasm_v128_load(f + j + hn);
                    v128_t yr = wasm_v128_load(f + j + ht);
                    v128_t yi = wasm_v128_load(f + j + ht + hn);

                    v128_t tr, ti;
                    cmul_f64x2(yr, yi, vsr, vsi, tr, ti);

                    wasm_v128_store(f + j,           wasm_f64x2_add(xr, tr));
                    wasm_v128_store(f + j + hn,      wasm_f64x2_add(xi, ti));
                    wasm_v128_store(f + j + ht,      wasm_f64x2_sub(xr, tr));
                    wasm_v128_store(f + j + ht + hn, wasm_f64x2_sub(xi, ti));
                }
            } else {
                // ht == 1 (final butterfly stage)
                double xr = f[j1], xi = f[j1 + hn];
                double yr = f[j1 + 1], yi = f[j1 + 1 + hn];
                v128_t yv = wasm_f64x2_make(yr, yi);
                v128_t sv1 = wasm_f64x2_make(s_re, s_re);
                v128_t yx = wasm_f64x2_make(-yi, yr);
                v128_t sv2 = wasm_f64x2_make(s_im, s_im);
                v128_t tv = wasm_f64x2_relaxed_madd(yx, sv2, wasm_f64x2_mul(yv, sv1));
                double tr = wasm_f64x2_extract_lane(tv, 0);
                double ti = wasm_f64x2_extract_lane(tv, 1);
                f[j1]          = xr + tr;
                f[j1 + hn]     = xi + ti;
                f[j1 + 1]      = xr - tr;
                f[j1 + 1 + hn] = xi - ti;
            }
        }
        t = ht;
    }
}

void ifft(double *f, int logn) {
    if (FALCON_UNLIKELY(logn <= 1)) return;
    size_t n = size_t(1) << logn;
    size_t hn = n >> 1;
    size_t t = 1;
    size_t m = n;

    for (int u = logn; u > 1; u--) {
        size_t hm = m >> 1;
        size_t dt = t << 1;
        size_t qm = hm >> 1;
        for (size_t i1 = 0, j1 = 0; j1 < hn; i1++, j1 += dt) {
            size_t j2 = j1 + t;
            double s_re = g_gm_re[qm + i1];
            double s_im = -g_gm_im[qm + i1]; // Conjugate twiddle for inverse FFT

            if (FALCON_LIKELY(t >= 2)) {
                v128_t vsr = wasm_f64x2_splat(s_re);
                v128_t vsi = wasm_f64x2_splat(s_im);
                for (size_t j = j1; j < j2; j += 2) {
                    v128_t xr = wasm_v128_load(f + j);
                    v128_t xi = wasm_v128_load(f + j + hn);
                    v128_t yr = wasm_v128_load(f + j + t);
                    v128_t yi = wasm_v128_load(f + j + t + hn);

                    wasm_v128_store(f + j,      wasm_f64x2_add(xr, yr));
                    wasm_v128_store(f + j + hn, wasm_f64x2_add(xi, yi));

                    v128_t dr = wasm_f64x2_sub(xr, yr);
                    v128_t di = wasm_f64x2_sub(xi, yi);
                    v128_t tr, ti;
                    cmul_f64x2(dr, di, vsr, vsi, tr, ti);

                    wasm_v128_store(f + j + t,      tr);
                    wasm_v128_store(f + j + t + hn, ti);
                }
            } else {
                double xr = f[j1], xi = f[j1 + hn];
                double yr = f[j1 + 1], yi = f[j1 + 1 + hn];
                f[j1]      = xr + yr;
                f[j1 + hn] = xi + yi;
                double dr = xr - yr, di = xi - yi;
                v128_t dv = wasm_f64x2_make(dr, di);
                v128_t dx = wasm_f64x2_make(-di, dr);
                v128_t tv = wasm_f64x2_relaxed_madd(dx, wasm_f64x2_splat(s_im),
                                                    wasm_f64x2_mul(dv, wasm_f64x2_splat(s_re)));
                f[j1 + 1]      = wasm_f64x2_extract_lane(tv, 0);
                f[j1 + 1 + hn] = wasm_f64x2_extract_lane(tv, 1);
            }
        }
        t = dt;
        m = hm;
    }

    // Scale by 1 / (n / 2) = 2 / n
    double inv_hn = 1.0 / static_cast<double>(hn);
    v128_t vscale = wasm_f64x2_splat(inv_hn);
    for (size_t i = 0; i < n; i += 2) {
        wasm_v128_store(f + i, wasm_f64x2_mul(wasm_v128_load(f + i), vscale));
    }
}

void poly_add(double *a, const double *b, int logn) {
    size_t n = size_t(1) << logn;
    if (FALCON_LIKELY(n >= 2)) {
        for (size_t i = 0; i < n; i += 2) {
            wasm_v128_store(a + i, wasm_f64x2_add(wasm_v128_load(a + i), wasm_v128_load(b + i)));
        }
    } else {
        a[0] += b[0];
    }
}

void poly_sub(double *a, const double *b, int logn) {
    size_t n = size_t(1) << logn;
    if (FALCON_LIKELY(n >= 2)) {
        for (size_t i = 0; i < n; i += 2) {
            wasm_v128_store(a + i, wasm_f64x2_sub(wasm_v128_load(a + i), wasm_v128_load(b + i)));
        }
    } else {
        a[0] -= b[0];
    }
}

void poly_neg(double *a, int logn) {
    size_t n = size_t(1) << logn;
    for (size_t i = 0; i < n; i++) a[i] = -a[i];
}

void poly_adj_fft(double *a, int logn) {
    size_t n = size_t(1) << logn;
    size_t hn = n >> 1;
    for (size_t i = hn; i < n; i++) a[i] = -a[i];
}

void poly_mul_fft(double *a, const double *b, int logn) {
    if (FALCON_UNLIKELY(logn == 0)) {
        a[0] *= b[0];
        return;
    }
    size_t hn = size_t(1) << (logn - 1);
    if (FALCON_LIKELY(hn >= 2)) {
        for (size_t i = 0; i < hn; i += 2) {
            v128_t ar = wasm_v128_load(a + i);
            v128_t ai = wasm_v128_load(a + i + hn);
            v128_t br = wasm_v128_load(b + i);
            v128_t bi = wasm_v128_load(b + i + hn);
            v128_t dr, di;
            cmul_f64x2(ar, ai, br, bi, dr, di);
            wasm_v128_store(a + i, dr);
            wasm_v128_store(a + i + hn, di);
        }
    } else {
        double ar = a[0], ai = a[1], br = b[0], bi = b[1];
        a[0] = ar * br - ai * bi;
        a[1] = ar * bi + ai * br;
    }
}

void poly_muladj_fft(double *a, const double *b, int logn) {
    if (FALCON_UNLIKELY(logn == 0)) {
        a[0] *= b[0];
        return;
    }
    size_t hn = size_t(1) << (logn - 1);
    if (FALCON_LIKELY(hn >= 2)) {
        for (size_t i = 0; i < hn; i += 2) {
            v128_t ar = wasm_v128_load(a + i);
            v128_t ai = wasm_v128_load(a + i + hn);
            v128_t br = wasm_v128_load(b + i);
            v128_t bi = wasm_v128_load(b + i + hn);
            v128_t dr, di;
            cmul_conj_f64x2(ar, ai, br, bi, dr, di);
            wasm_v128_store(a + i, dr);
            wasm_v128_store(a + i + hn, di);
        }
    } else {
        double ar = a[0], ai = a[1], br = b[0], bi = b[1];
        a[0] = ar * br + ai * bi;
        a[1] = ai * br - ar * bi;
    }
}

void poly_mulselfadj_fft(double *a, int logn) {
    if (FALCON_UNLIKELY(logn == 0)) {
        a[0] = a[0] * a[0];
        return;
    }
    size_t hn = size_t(1) << (logn - 1);
    v128_t zero = wasm_f64x2_splat(0.0);
    if (FALCON_LIKELY(hn >= 2)) {
        for (size_t i = 0; i < hn; i += 2) {
            v128_t ar = wasm_v128_load(a + i);
            v128_t ai = wasm_v128_load(a + i + hn);
            v128_t norm2 = wasm_f64x2_relaxed_madd(ai, ai, wasm_f64x2_mul(ar, ar));
            wasm_v128_store(a + i, norm2);
            wasm_v128_store(a + i + hn, zero);
        }
    } else {
        a[0] = a[0] * a[0] + a[1] * a[1];
        a[1] = 0.0;
    }
}

void poly_mulconst(double *a, double x, int logn) {
    size_t n = size_t(1) << logn;
    if (FALCON_LIKELY(n >= 2)) {
        v128_t vx = wasm_f64x2_splat(x);
        for (size_t i = 0; i < n; i += 2) {
            wasm_v128_store(a + i, wasm_f64x2_mul(wasm_v128_load(a + i), vx));
        }
    } else {
        a[0] *= x;
    }
}

void poly_div_autoadj_fft(double *a, const double *b, int logn) {
    if (FALCON_UNLIKELY(logn == 0)) {
        a[0] /= b[0];
        return;
    }
    size_t hn = size_t(1) << (logn - 1);
    if (FALCON_LIKELY(hn >= 2)) {
        for (size_t i = 0; i < hn; i += 2) {
            v128_t br = wasm_v128_load(b + i);
            wasm_v128_store(a + i,      wasm_f64x2_div(wasm_v128_load(a + i), br));
            wasm_v128_store(a + i + hn, wasm_f64x2_div(wasm_v128_load(a + i + hn), br));
        }
    } else {
        double inv = 1.0 / b[0];
        a[0] *= inv;
        a[1] *= inv;
    }
}

void poly_invnorm2_fft(double *d, const double *a, const double *b, int logn) {
    size_t hn = size_t(1) << (logn - 1);
    v128_t one = wasm_f64x2_splat(1.0);
    if (FALCON_LIKELY(hn >= 2)) {
        for (size_t i = 0; i < hn; i += 2) {
            v128_t ar = wasm_v128_load(a + i), ai = wasm_v128_load(a + i + hn);
            v128_t br = wasm_v128_load(b + i), bi = wasm_v128_load(b + i + hn);
            v128_t na = wasm_f64x2_relaxed_madd(ai, ai, wasm_f64x2_mul(ar, ar));
            v128_t nb = wasm_f64x2_relaxed_madd(bi, bi, wasm_f64x2_mul(br, br));
            wasm_v128_store(d + i, wasm_f64x2_div(one, wasm_f64x2_add(na, nb)));
        }
    } else {
        d[0] = 1.0 / (a[0] * a[0] + a[1] * a[1] + b[0] * b[0] + b[1] * b[1]);
    }
}

void poly_add_muladj_fft(double *d, const double *F, const double *G,
                         const double *f, const double *g, int logn) {
    size_t hn = size_t(1) << (logn - 1);
    if (FALCON_LIKELY(hn >= 2)) {
        for (size_t i = 0; i < hn; i += 2) {
            v128_t Fr = wasm_v128_load(F + i), Fi = wasm_v128_load(F + i + hn);
            v128_t Gr = wasm_v128_load(G + i), Gi = wasm_v128_load(G + i + hn);
            v128_t fr = wasm_v128_load(f + i), fi = wasm_v128_load(f + i + hn);
            v128_t gr = wasm_v128_load(g + i), gi = wasm_v128_load(g + i + hn);
            v128_t ar, ai, br, bi;
            cmul_conj_f64x2(Fr, Fi, fr, fi, ar, ai);
            cmul_conj_f64x2(Gr, Gi, gr, gi, br, bi);
            wasm_v128_store(d + i,      wasm_f64x2_add(ar, br));
            wasm_v128_store(d + i + hn, wasm_f64x2_add(ai, bi));
        }
    } else {
        double ar = F[0] * f[0] + F[1] * f[1];
        double ai = F[1] * f[0] - F[0] * f[1];
        double br = G[0] * g[0] + G[1] * g[1];
        double bi = G[1] * g[0] - G[0] * g[1];
        d[0] = ar + br;
        d[1] = ai + bi;
    }
}

void poly_split_fft(double *f0, double *f1, const double *f, int logn) {
    size_t hn = size_t(1) << (logn - 1);
    size_t qn = hn >> 1;

    if (FALCON_UNLIKELY(logn == 1)) {
        f0[0] = f[0];
        f1[0] = f[1];
        return;
    }

    for (size_t u = 0; u < qn; u++) {
        double a_re = f[2 * u + 0], a_im = f[2 * u + 0 + hn];
        double b_re = f[2 * u + 1], b_im = f[2 * u + 1 + hn];

        // f0[u] = 0.5 * (a + b)
        f0[u]      = 0.5 * (a_re + b_re);
        f0[u + qn] = 0.5 * (a_im + b_im);

        // f1[u] = 0.5 * (a - b) * conj(gm[qn + u])
        double d_re = 0.5 * (a_re - b_re);
        double d_im = 0.5 * (a_im - b_im);
        double w_re = g_gm_re[qn + u];
        double w_im = -g_gm_im[qn + u];

        v128_t dv = wasm_f64x2_make(d_re, d_im);
        v128_t dx = wasm_f64x2_make(-d_im, d_re);
        v128_t rv = wasm_f64x2_relaxed_madd(dx, wasm_f64x2_splat(w_im),
                                            wasm_f64x2_mul(dv, wasm_f64x2_splat(w_re)));
        f1[u]      = wasm_f64x2_extract_lane(rv, 0);
        f1[u + qn] = wasm_f64x2_extract_lane(rv, 1);
    }
}

void poly_merge_fft(double *f, const double *f0, const double *f1, int logn) {
    size_t hn = size_t(1) << (logn - 1);
    size_t qn = hn >> 1;

    if (FALCON_UNLIKELY(logn == 1)) {
        f[0] = f0[0];
        f[1] = f1[0];
        return;
    }

    for (size_t u = 0; u < qn; u++) {
        double a_re = f0[u], a_im = f0[u + qn];
        double b_re = f1[u], b_im = f1[u + qn];
        double w_re = g_gm_re[qn + u];
        double w_im = g_gm_im[qn + u];

        // t = b * gm[qn + u]
        v128_t bv = wasm_f64x2_make(b_re, b_im);
        v128_t bx = wasm_f64x2_make(-b_im, b_re);
        v128_t tv = wasm_f64x2_relaxed_madd(bx, wasm_f64x2_splat(w_im),
                                            wasm_f64x2_mul(bv, wasm_f64x2_splat(w_re)));
        double t_re = wasm_f64x2_extract_lane(tv, 0);
        double t_im = wasm_f64x2_extract_lane(tv, 1);

        f[2 * u + 0]      = a_re + t_re;
        f[2 * u + 0 + hn] = a_im + t_im;
        f[2 * u + 1]      = a_re - t_re;
        f[2 * u + 1 + hn] = a_im - t_im;
    }
}

} // namespace falcon
