#include "ocean.hpp"
#include "kiss_fftnd.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static kiss_fft_cpx g_spec_h[OCEAN_CELLS];
static kiss_fft_cpx g_spec_dx[OCEAN_CELLS];
static kiss_fft_cpx g_spec_dz[OCEAN_CELLS];
static kiss_fft_cpx g_spec_sx[OCEAN_CELLS];
static kiss_fft_cpx g_spec_sz[OCEAN_CELLS];
static kiss_fft_cpx g_spec_jxx[OCEAN_CELLS];
static kiss_fft_cpx g_spec_jzz[OCEAN_CELLS];
static kiss_fft_cpx g_spec_jxz[OCEAN_CELLS];

static kiss_fft_cpx g_spat_buf[OCEAN_CELLS];

static void synthesize_spectra_simd(
    const OceanSpectrum *spec,
    float time_s,
    float &spec_energy_out
) {
    double energy_sum = 0.0;

    for (int i = 0; i < OCEAN_CELLS; i += 4) {
        v128_t v_wt = wasm_f32x4_mul(wasm_v128_load(&spec->omega[i]), wasm_f32x4_splat(time_s));

        /* Scalar trig for 4 phases, then SIMD128 complex multiply & derivative synthesis */
        float c0 = cosf(wasm_f32x4_extract_lane(v_wt, 0));
        float c1 = cosf(wasm_f32x4_extract_lane(v_wt, 1));
        float c2 = cosf(wasm_f32x4_extract_lane(v_wt, 2));
        float c3 = cosf(wasm_f32x4_extract_lane(v_wt, 3));
        float s0 = sinf(wasm_f32x4_extract_lane(v_wt, 0));
        float s1 = sinf(wasm_f32x4_extract_lane(v_wt, 1));
        float s2 = sinf(wasm_f32x4_extract_lane(v_wt, 2));
        float s3 = sinf(wasm_f32x4_extract_lane(v_wt, 3));

        v128_t v_cos = wasm_f32x4_make(c0, c1, c2, c3);
        v128_t v_sin = wasm_f32x4_make(s0, s1, s2, s3);

        v128_t h0r  = wasm_v128_load(&spec->h0_re[i]);
        v128_t h0i  = wasm_v128_load(&spec->h0_im[i]);
        v128_t h0cr = wasm_v128_load(&spec->h0c_re[i]);
        v128_t h0ci = wasm_v128_load(&spec->h0c_im[i]);

        /* h0 * (cos + i*sin) + h0c * (cos - i*sin) */
        v128_t hr = wasm_f32x4_add(
            wasm_f32x4_sub(wasm_f32x4_mul(h0r, v_cos), wasm_f32x4_mul(h0i, v_sin)),
            wasm_f32x4_add(wasm_f32x4_mul(h0cr, v_cos), wasm_f32x4_mul(h0ci, v_sin))
        );
        v128_t hi = wasm_f32x4_add(
            wasm_f32x4_add(wasm_f32x4_mul(h0r, v_sin), wasm_f32x4_mul(h0i, v_cos)),
            wasm_f32x4_sub(wasm_f32x4_mul(h0ci, v_cos), wasm_f32x4_mul(h0cr, v_sin))
        );

        v128_t e2 = wasm_f32x4_add(wasm_f32x4_mul(hr, hr), wasm_f32x4_mul(hi, hi));
        energy_sum += (double)wasm_f32x4_extract_lane(e2, 0)
                    + (double)wasm_f32x4_extract_lane(e2, 1)
                    + (double)wasm_f32x4_extract_lane(e2, 2)
                    + (double)wasm_f32x4_extract_lane(e2, 3);

        v128_t kx = wasm_v128_load(&spec->kx_arr[i]);
        v128_t kz = wasm_v128_load(&spec->kz_arr[i]);
        v128_t invk = wasm_v128_load(&spec->inv_k_arr[i]);

        v128_t kxn = wasm_f32x4_mul(kx, invk);
        v128_t kzn = wasm_f32x4_mul(kz, invk);

        /* -i * k_norm * (hr + i*hi) = (k_norm * hi) + i * (-k_norm * hr) */
        v128_t dxr = wasm_f32x4_mul(kxn, hi);
        v128_t dxi = wasm_f32x4_neg(wasm_f32x4_mul(kxn, hr));
        v128_t dzr = wasm_f32x4_mul(kzn, hi);
        v128_t dzi = wasm_f32x4_neg(wasm_f32x4_mul(kzn, hr));

        /* +i * k * (hr + i*hi) = (-k * hi) + i * (k * hr) */
        v128_t sxr = wasm_f32x4_neg(wasm_f32x4_mul(kx, hi));
        v128_t sxi = wasm_f32x4_mul(kx, hr);
        v128_t szr = wasm_f32x4_neg(wasm_f32x4_mul(kz, hi));
        v128_t szi = wasm_f32x4_mul(kz, hr);

        /* Jacobian spectral factors: dDx/dx = i * kx * Dx_tilde = (kx^2/|k|) * h_tilde */
        v128_t jxx_f = wasm_f32x4_mul(kx, kxn);
        v128_t jzz_f = wasm_f32x4_mul(kz, kzn);
        v128_t jxz_f = wasm_f32x4_mul(kx, kzn);

        v128_t jxxr = wasm_f32x4_mul(jxx_f, hr), jxxi = wasm_f32x4_mul(jxx_f, hi);
        v128_t jzzr = wasm_f32x4_mul(jzz_f, hr), jzzi = wasm_f32x4_mul(jzz_f, hi);
        v128_t jxzr = wasm_f32x4_mul(jxz_f, hr), jxzi = wasm_f32x4_mul(jxz_f, hi);

        float hr_a[4], hi_a[4], dxr_a[4], dxi_a[4], dzr_a[4], dzi_a[4];
        float sxr_a[4], sxi_a[4], szr_a[4], szi_a[4];
        float jxxr_a[4], jxxi_a[4], jzzr_a[4], jzzi_a[4], jxzr_a[4], jxzi_a[4];

        wasm_v128_store(hr_a, hr);     wasm_v128_store(hi_a, hi);
        wasm_v128_store(dxr_a, dxr);   wasm_v128_store(dxi_a, dxi);
        wasm_v128_store(dzr_a, dzr);   wasm_v128_store(dzi_a, dzi);
        wasm_v128_store(sxr_a, sxr);   wasm_v128_store(sxi_a, sxi);
        wasm_v128_store(szr_a, szr);   wasm_v128_store(szi_a, szi);
        wasm_v128_store(jxxr_a, jxxr); wasm_v128_store(jxxi_a, jxxi);
        wasm_v128_store(jzzr_a, jzzr); wasm_v128_store(jzzi_a, jzzi);
        wasm_v128_store(jxzr_a, jxzr); wasm_v128_store(jxzi_a, jxzi);

        for (int k = 0; k < 4; k++) {
            int p = i + k;
            g_spec_h[p]   = { hr_a[k],   hi_a[k] };
            g_spec_dx[p]  = { dxr_a[k],  dxi_a[k] };
            g_spec_dz[p]  = { dzr_a[k],  dzi_a[k] };
            g_spec_sx[p]  = { sxr_a[k],  sxi_a[k] };
            g_spec_sz[p]  = { szr_a[k],  szi_a[k] };
            g_spec_jxx[p] = { jxxr_a[k], jxxi_a[k] };
            g_spec_jzz[p] = { jzzr_a[k], jzzi_a[k] };
            g_spec_jxz[p] = { jxzr_a[k], jxzi_a[k] };
        }
    }

    spec_energy_out = (float)energy_sum;
}

static void run_ifft2d_real(kiss_fftnd_cfg cfg, const kiss_fft_cpx *in, float *out_real) {
    kiss_fftnd(cfg, in, g_spat_buf);
    for (int i = 0; i < OCEAN_CELLS; i++) {
        out_real[i] = g_spat_buf[i].r;
    }
}

void ocean_evaluate_frame(const OceanSpectrum *spec, const OceanParams &params, float time_s, OceanFrame *out) {
    float spec_energy = 0.0f;
    synthesize_spectra_simd(spec, time_s, spec_energy);

    int dims[2] = { OCEAN_N, OCEAN_N };
    kiss_fftnd_cfg cfg = kiss_fftnd_alloc(dims, 2, 1, nullptr, nullptr);

    static float jxx[OCEAN_CELLS];
    static float jzz[OCEAN_CELLS];
    static float jxz[OCEAN_CELLS];
    static float sx_arr[OCEAN_CELLS];
    static float sz_arr[OCEAN_CELLS];

    run_ifft2d_real(cfg, g_spec_h,   out->height);
    run_ifft2d_real(cfg, g_spec_dx,  out->disp_x);
    run_ifft2d_real(cfg, g_spec_dz,  out->disp_z);
    run_ifft2d_real(cfg, g_spec_sx,  sx_arr);
    run_ifft2d_real(cfg, g_spec_sz,  sz_arr);
    run_ifft2d_real(cfg, g_spec_jxx, jxx);
    run_ifft2d_real(cfg, g_spec_jzz, jzz);
    run_ifft2d_real(cfg, g_spec_jxz, jxz);

    free(cfg);

    /* Post-process normals, choppy displacement, Jacobian determinant, and Parseval check via SIMD128 */
    v128_t v_lambda = wasm_f32x4_splat(params.choppiness);
    v128_t v_one = wasm_f32x4_splat(1.0f);
    double spatial_e = 0.0;
    float max_crest = -1e9f;
    uint32_t foam_cnt = 0;

    for (int i = 0; i < OCEAN_CELLS; i += 4) {
        v128_t vh = wasm_v128_load(&out->height[i]);
        v128_t vdx = wasm_f32x4_mul(wasm_v128_load(&out->disp_x[i]), v_lambda);
        v128_t vdz = wasm_f32x4_mul(wasm_v128_load(&out->disp_z[i]), v_lambda);
        wasm_v128_store(&out->disp_x[i], vdx);
        wasm_v128_store(&out->disp_z[i], vdz);

        v128_t vh2 = wasm_f32x4_mul(vh, vh);
        spatial_e += (double)wasm_f32x4_extract_lane(vh2, 0)
                   + (double)wasm_f32x4_extract_lane(vh2, 1)
                   + (double)wasm_f32x4_extract_lane(vh2, 2)
                   + (double)wasm_f32x4_extract_lane(vh2, 3);

        for (int k = 0; k < 4; k++) {
            float hval = out->height[i + k];
            if (hval > max_crest) max_crest = hval;
        }

        /* Surface normal (-sx, 1, -sz) normalized */
        v128_t nx = wasm_f32x4_neg(wasm_v128_load(&sx_arr[i]));
        v128_t nz = wasm_f32x4_neg(wasm_v128_load(&sz_arr[i]));
        v128_t len2 = wasm_f32x4_add(v_one, wasm_f32x4_add(wasm_f32x4_mul(nx, nx), wasm_f32x4_mul(nz, nz)));
        v128_t inv_len = wasm_f32x4_div(v_one, wasm_f32x4_sqrt(len2));
        wasm_v128_store(&out->norm_x[i], wasm_f32x4_mul(nx, inv_len));
        wasm_v128_store(&out->norm_y[i], inv_len);
        wasm_v128_store(&out->norm_z[i], wasm_f32x4_mul(nz, inv_len));

        /* Jacobian determinant J = (1 + lambda*Jxx)*(1 + lambda*Jzz) - (lambda*Jxz)^2 */
        v128_t txx = wasm_f32x4_add(v_one, wasm_f32x4_mul(v_lambda, wasm_v128_load(&jxx[i])));
        v128_t tzz = wasm_f32x4_add(v_one, wasm_f32x4_mul(v_lambda, wasm_v128_load(&jzz[i])));
        v128_t txz = wasm_f32x4_mul(v_lambda, wasm_v128_load(&jxz[i]));
        v128_t det = wasm_f32x4_sub(wasm_f32x4_mul(txx, tzz), wasm_f32x4_mul(txz, txz));
        wasm_v128_store(&out->jacobian[i], det);

        for (int k = 0; k < 4; k++) {
            if (out->jacobian[i + k] < 0.35f) {
                foam_cnt++;
            }
        }
    }

    out->foam_count = foam_cnt;
    out->spec_energy = spec_energy;
    out->spatial_energy = (float)(spatial_e / (double)OCEAN_CELLS);
    out->max_crest = max_crest;
}
