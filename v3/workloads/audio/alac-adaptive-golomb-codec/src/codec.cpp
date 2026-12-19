#include "alac.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static inline int32_t sign_only(int32_t x) {
    return (x > 0) ? 1 : ((x < 0) ? -1 : 0);
}

static inline uint32_t count_leading_zeros32(uint32_t x) {
    return x ? (uint32_t)__builtin_clz(x) : 32u;
}

/*
 * Reversible ALAC adaptive stereo mid/side decorrelation:
 *   right_d = left - right
 *   left_d  = left - ((right_d * leftweight) >> shift)
 */
static void decorrelate_stereo(
    const int32_t *left, const int32_t *right,
    int32_t *u_out, int32_t *v_out,
    int n, uint8_t shift, uint8_t weight)
{
    for (int i = 0; i < n; i++) {
        int32_t l = left[i];
        int32_t r = right[i];
        int32_t diff = l - r;
        int32_t mid = l - ((diff * (int32_t)weight) >> shift);
        u_out[i] = mid;
        v_out[i] = diff;
    }
}

static void recorrelate_stereo(
    const int32_t *u_in, const int32_t *v_in,
    int32_t *left_out, int32_t *right_out,
    int n, uint8_t shift, uint8_t weight)
{
    for (int i = 0; i < n; i++) {
        int32_t mid = u_in[i];
        int32_t diff = v_in[i];
        int32_t l = mid + ((diff * (int32_t)weight) >> shift);
        int32_t r = l - diff;
        left_out[i] = l;
        right_out[i] = r;
    }
}

/*
 * Wasm 3.0 relaxed-simd stereo correlation / energy scorer.
 */
float alac_score_frame_energy_simd(const int32_t *left, const int32_t *right, int nsamples) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    const v128_t scale = wasm_f32x4_splat(1.0f / 32768.0f);
    for (int i = 0; i + 4 <= nsamples; i += 4) {
        v128_t vl = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_v128_load(&left[i])), scale);
        v128_t vr = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(wasm_v128_load(&right[i])), scale);
        v128_t diff = wasm_f32x4_sub(vl, vr);
        acc = wasm_f32x4_relaxed_madd(diff, diff, acc);
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    return tmp[0] + tmp[1] + tmp[2] + tmp[3];
}

/*
 * Estimate initial LPC FIR coefficients via 8-order Levinson-Durbin on signal deltas.
 */
static void estimate_lpc_coefs(const int32_t *in, int n, int order, uint8_t den_shift, int16_t *coefs_out) {
    double r[ALAC_MAX_ORDER + 1];
    for (int lag = 0; lag <= order; lag++) {
        double s = 0.0;
        for (int i = lag + 1; i < n; i++) {
            double d0 = (double)(in[i] - in[i - 1]);
            double d1 = (double)(in[i - lag] - in[i - lag - 1]);
            s += d0 * d1;
        }
        r[lag] = s;
    }
    r[0] += 1.0;

    double a[ALAC_MAX_ORDER + 1] = {0};
    double b[ALAC_MAX_ORDER + 1] = {0};
    a[0] = 1.0;
    double err = r[0];

    for (int m = 1; m <= order; m++) {
        double acc = r[m];
        for (int j = 1; j < m; j++) acc += a[j] * r[m - j];
        double k = (err > 1e-9) ? (-acc / err) : 0.0;
        if (k > 0.95) k = 0.95;
        if (k < -0.95) k = -0.95;
        b[0] = 1.0;
        for (int j = 1; j < m; j++) b[j] = a[j] + k * a[m - j];
        b[m] = k;
        for (int j = 0; j <= m; j++) a[j] = b[j];
        err *= (1.0 - k * k);
    }

    int scale = 1 << den_shift;
    for (int j = 0; j < order; j++) {
        /* ALAC predictor predicts delta_0 from sum coefs[j] * delta_{j+1} */
        double c = -a[j + 1] * (double)scale;
        int32_t qc = (int32_t)floor(c + 0.5);
        if (qc > 16384) qc = 16384;
        if (qc < -16384) qc = -16384;
        coefs_out[j] = (int16_t)qc;
    }
}

/*
 * Exact reversible ALAC adaptive FIR predictor (encoder).
 * Modifies working `coefs` identically to the decoder so reconstruction is 100% lossless!
 */
static void alac_predict_encode(
    const int32_t *pc, int32_t *res, int n,
    const int16_t *init_coefs, int order, uint8_t den_shift)
{
    int16_t coefs[ALAC_MAX_ORDER];
    for (int j = 0; j < order; j++) coefs[j] = init_coefs[j];

    res[0] = pc[0];
    int warmup = (n < order + 1) ? n : (order + 1);
    for (int i = 1; i < warmup; i++) {
        res[i] = pc[i] - pc[i - 1];
    }

    int32_t den_half = 1 << (den_shift - 1);
    for (int i = order + 1; i < n; i++) {
        int32_t base = pc[i - order - 1];
        int64_t sum = 0;
        for (int j = 0; j < order; j++) {
            int32_t d = pc[i - 1 - j] - base;
            sum += (int64_t)d * (int64_t)coefs[j];
        }
        int32_t pred = base + (int32_t)((sum + den_half) >> den_shift);
        int32_t err = pc[i] - pred;
        res[i] = err;

        /* LMS sign-sign coefficient adaptation (must match decoder bit-for-bit) */
        if (err > 0) {
            int32_t rem = err;
            for (int j = order - 1; j >= 0 && rem > 0; j--) {
                int32_t d = base - pc[i - 1 - j];
                int32_t sgn = sign_only(d);
                coefs[j] = (int16_t)(coefs[j] - sgn);
                if (sgn != 0) {
                    int32_t dd = (d < 0) ? -d : d;
                    rem -= (dd >> den_shift) + 1;
                }
            }
        } else if (err < 0) {
            int32_t rem = -err;
            for (int j = order - 1; j >= 0 && rem > 0; j--) {
                int32_t d = base - pc[i - 1 - j];
                int32_t sgn = sign_only(d);
                coefs[j] = (int16_t)(coefs[j] + sgn);
                if (sgn != 0) {
                    int32_t dd = (d < 0) ? -d : d;
                    rem -= (dd >> den_shift) + 1;
                }
            }
        }
    }
}

static void alac_predict_decode(
    const int32_t *res, int32_t *pc, int n,
    const int16_t *init_coefs, int order, uint8_t den_shift)
{
    int16_t coefs[ALAC_MAX_ORDER];
    for (int j = 0; j < order; j++) coefs[j] = init_coefs[j];

    pc[0] = res[0];
    int warmup = (n < order + 1) ? n : (order + 1);
    for (int i = 1; i < warmup; i++) {
        pc[i] = pc[i - 1] + res[i];
    }

    int32_t den_half = 1 << (den_shift - 1);
    for (int i = order + 1; i < n; i++) {
        int32_t base = pc[i - order - 1];
        int64_t sum = 0;
        for (int j = 0; j < order; j++) {
            int32_t d = pc[i - 1 - j] - base;
            sum += (int64_t)d * (int64_t)coefs[j];
        }
        int32_t pred = base + (int32_t)((sum + den_half) >> den_shift);
        int32_t err = res[i];
        pc[i] = pred + err;

        if (err > 0) {
            int32_t rem = err;
            for (int j = order - 1; j >= 0 && rem > 0; j--) {
                int32_t d = base - pc[i - 1 - j];
                int32_t sgn = sign_only(d);
                coefs[j] = (int16_t)(coefs[j] - sgn);
                if (sgn != 0) {
                    int32_t dd = (d < 0) ? -d : d;
                    rem -= (dd >> den_shift) + 1;
                }
            }
        } else if (err < 0) {
            int32_t rem = -err;
            for (int j = order - 1; j >= 0 && rem > 0; j--) {
                int32_t d = base - pc[i - 1 - j];
                int32_t sgn = sign_only(d);
                coefs[j] = (int16_t)(coefs[j] + sgn);
                if (sgn != 0) {
                    int32_t dd = (d < 0) ? -d : d;
                    rem -= (dd >> den_shift) + 1;
                }
            }
        }
    }
}

/*
 * ALAC dynamic Golomb-Rice encoder (`dyn_jam`) with adaptive history & zero-run mode.
 */
static void rice_encode_channel(BitWriter &bw, const int32_t *res, int n, int bit_depth) {
    uint32_t history = ALAC_MB0;
    int sign_modifier = 0;
    int i = 0;

    while (i < n) {
        uint32_t k = 31u - count_leading_zeros32((history >> 9) + 3u);
        if (k > ALAC_KB0) k = ALAC_KB0;

        int32_t s = res[i];
        uint32_t u = (s >= 0) ? (uint32_t)(s * 2) : (uint32_t)(-s * 2 - 1);
        uint32_t val = u - (uint32_t)sign_modifier;
        sign_modifier = 0;

        uint32_t m = (1u << k) - 1u;
        uint32_t q = (k == 0) ? val : (val / m);

        if (q >= ALAC_MAX_PREFIX) {
            bw.write_bits((1u << ALAC_MAX_PREFIX) - 1u, (int)ALAC_MAX_PREFIX);
            bw.write_bits(val, bit_depth);
        } else {
            if (q > 0) {
                bw.write_bits((1u << q) - 1u, (int)q);
            }
            bw.write_bit(0);
            if (k > 1) {
                uint32_t rem = val - q * m;
                if (rem == 0) {
                    bw.write_bits(0, (int)k - 1);
                } else {
                    /* Truncated binary / Rice suffix */
                    uint32_t threshold = (1u << k) - m; /* = 1 */
                    if (rem < threshold) {
                        bw.write_bits(rem, (int)k - 1);
                    } else {
                        bw.write_bits(rem + threshold, (int)k);
                    }
                }
            }
        }

        if (u > 0xFFFFu) {
            history = 0xFFFFu;
        } else {
            history += u * ALAC_PB0 - ((history * ALAC_PB0) >> 9);
        }
        i++;

        /* Zero-run RLE mode when history is very small */
        if (history < 128u && i < n) {
            uint32_t run = 0;
            while (i + (int)run < n && res[i + (int)run] == 0 && run < 65535u) {
                run++;
            }
            uint32_t rk = 7u - count_leading_zeros32(history) + ((history + 16u) >> 6);
            if (rk > ALAC_KB0) rk = ALAC_KB0;
            uint32_t rm = (1u << rk) - 1u;
            uint32_t rq = (rk == 0) ? run : (run / rm);
            if (rq >= ALAC_MAX_PREFIX) {
                bw.write_bits((1u << ALAC_MAX_PREFIX) - 1u, (int)ALAC_MAX_PREFIX);
                bw.write_bits(run, 16);
            } else {
                if (rq > 0) bw.write_bits((1u << rq) - 1u, (int)rq);
                bw.write_bit(0);
                if (rk > 1) {
                    uint32_t rrem = run - rq * rm;
                    if (rrem == 0) {
                        bw.write_bits(0, (int)rk - 1);
                    } else {
                        bw.write_bits(rrem + 1u, (int)rk);
                    }
                }
            }
            history = 0;
            i += (int)run;
            if (run < 65535u) sign_modifier = 1;
        }
    }
}

static void rice_decode_channel(BitReader &br, int32_t *res, int n, int bit_depth) {
    uint32_t history = ALAC_MB0;
    int sign_modifier = 0;
    int i = 0;

    while (i < n) {
        uint32_t k = 31u - count_leading_zeros32((history >> 9) + 3u);
        if (k > ALAC_KB0) k = ALAC_KB0;

        uint32_t q = 0;
        while (q < ALAC_MAX_PREFIX && br.read_bit() == 1u) {
            q++;
        }

        uint32_t val;
        if (q >= ALAC_MAX_PREFIX) {
            val = br.read_bits(bit_depth);
        } else {
            uint32_t m = (1u << k) - 1u;
            uint32_t rem = 0;
            if (k > 1) {
                uint32_t x = br.read_bits((int)k - 1);
                if (x > 0) {
                    uint32_t extra = br.read_bit();
                    rem = ((x << 1) | extra) - 1u;
                }
            }
            val = q * m + rem;
        }

        uint32_t u = val + (uint32_t)sign_modifier;
        sign_modifier = 0;
        res[i] = (u & 1u) ? -(int32_t)((u + 1u) >> 1) : (int32_t)(u >> 1);

        if (u > 0xFFFFu) {
            history = 0xFFFFu;
        } else {
            history += u * ALAC_PB0 - ((history * ALAC_PB0) >> 9);
        }
        i++;

        if (history < 128u && i < n) {
            uint32_t rk = 7u - count_leading_zeros32(history) + ((history + 16u) >> 6);
            if (rk > ALAC_KB0) rk = ALAC_KB0;
            uint32_t rq = 0;
            while (rq < ALAC_MAX_PREFIX && br.read_bit() == 1u) rq++;
            uint32_t run = 0;
            if (rq >= ALAC_MAX_PREFIX) {
                run = br.read_bits(16);
            } else {
                uint32_t rm = (1u << rk) - 1u;
                uint32_t rrem = 0;
                if (rk > 1) {
                    uint32_t x = br.read_bits((int)rk - 1);
                    if (x > 0) {
                        uint32_t extra = br.read_bit();
                        rrem = ((x << 1) | extra) - 1u;
                    }
                }
                run = rq * rm + rrem;
            }
            for (uint32_t r = 0; r < run && i < n; r++) {
                res[i++] = 0;
            }
            history = 0;
            if (run < 65535u) sign_modifier = 1;
        }
    }
}

void alac_encode_stereo_frame(
    const int32_t *left, const int32_t *right, int nsamples,
    AlacHeader &hdr, uint8_t *out_bytes, size_t out_cap, size_t &out_len)
{
    int32_t *u = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)nsamples);
    int32_t *v = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)nsamples);
    int32_t *res0 = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)nsamples);
    int32_t *res1 = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)nsamples);

    /* Search optimal stereo decorrelation parameters (shift=2, weight in 0..4) */
    uint8_t best_w = 0;
    int64_t best_cost = 0x7FFFFFFFFFFFFFFFLL;
    for (uint8_t w = 0; w <= 4; w++) {
        decorrelate_stereo(left, right, u, v, nsamples, 2, w);
        int64_t cost = 0;
        for (int i = 1; i < nsamples; i++) {
            int64_t du = (int64_t)(u[i] - u[i - 1]);
            int64_t dv = (int64_t)(v[i] - v[i - 1]);
            cost += (du < 0 ? -du : du) + (dv < 0 ? -dv : dv);
        }
        if (cost < best_cost) {
            best_cost = cost;
            best_w = w;
        }
    }

    hdr.interlacing_shift = 2;
    hdr.interlacing_leftweight = best_w;
    decorrelate_stereo(left, right, u, v, nsamples, hdr.interlacing_shift, hdr.interlacing_leftweight);

    hdr.order[0] = 8;
    hdr.order[1] = 4;
    hdr.den_shift[0] = 9;
    hdr.den_shift[1] = 9;

    estimate_lpc_coefs(u, nsamples, hdr.order[0], hdr.den_shift[0], hdr.coefs[0]);
    estimate_lpc_coefs(v, nsamples, hdr.order[1], hdr.den_shift[1], hdr.coefs[1]);

    alac_predict_encode(u, res0, nsamples, hdr.coefs[0], hdr.order[0], hdr.den_shift[0]);
    alac_predict_encode(v, res1, nsamples, hdr.coefs[1], hdr.order[1], hdr.den_shift[1]);

    BitWriter bw;
    bw.init(out_bytes, out_cap);
    /* Bit width of 20 accommodates decorrelated stereo diffs for 16-bit PCM cleanly */
    rice_encode_channel(bw, res0, nsamples, 20);
    rice_encode_channel(bw, res1, nsamples, 20);
    hdr.payload_bits = (uint32_t)bw.bit_pos;
    out_len = bw.byte_len();

    glorp_free(res1);
    glorp_free(res0);
    glorp_free(v);
    glorp_free(u);
}

void alac_decode_stereo_frame(
    const AlacHeader &hdr, const uint8_t *in_bytes, size_t in_len,
    int32_t *out_left, int32_t *out_right, int nsamples)
{
    int32_t *res0 = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)nsamples);
    int32_t *res1 = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)nsamples);
    int32_t *u = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)nsamples);
    int32_t *v = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)nsamples);

    BitReader br;
    br.init(in_bytes, in_len);
    rice_decode_channel(br, res0, nsamples, 20);
    rice_decode_channel(br, res1, nsamples, 20);

    alac_predict_decode(res0, u, nsamples, hdr.coefs[0], hdr.order[0], hdr.den_shift[0]);
    alac_predict_decode(res1, v, nsamples, hdr.coefs[1], hdr.order[1], hdr.den_shift[1]);

    recorrelate_stereo(u, v, out_left, out_right, nsamples, hdr.interlacing_shift, hdr.interlacing_leftweight);

    glorp_free(v);
    glorp_free(u);
    glorp_free(res1);
    glorp_free(res0);
}
