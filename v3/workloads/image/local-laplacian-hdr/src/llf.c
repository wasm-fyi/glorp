#include "llf.h"

/* Paris-Hasinoff smooth remapping curve:
 * - For |i - g| <= sigma_r: r(i, g) = g + sign(d) * sigma_r * (|d|/sigma_r)^alpha
 *   (when alpha < 1, boosts subtle micro-details without ringing)
 * - For |i - g| > sigma_r:  r(i, g) = g + sign(d) * (beta * (|d| - sigma_r) + sigma_r)
 *   (when beta < 1, compresses strong HDR edges without bright/dark halos)
 */
static void remap_image_for_sample(
    const FloatImage *src,
    FloatImage *dst,
    float g_ref,
    float alpha,
    float beta,
    float sigma_r
) {
    const int n = src->width * src->height;
    const float inv_sigma = 1.0f / sigma_r;

    const v128_t vg = wasm_f32x4_splat(g_ref);
    const v128_t vsig = wasm_f32x4_splat(sigma_r);
    const v128_t vbeta = wasm_f32x4_splat(beta);
    const v128_t veps = wasm_f32x4_splat(1e-7f);
    const v128_t vzero = wasm_f32x4_splat(0.0f);

    /* Fast piecewise-smooth detail boost approximation for SIMD vector lane,
     * paired with exact power curve for fine scalar agreement where needed:
     * Let u = |d| / sigma_r in [0, 1]. For alpha = 0.35, u^alpha is smoothly
     * approximated or evaluated; here we compute exact powf in scalar for edge
     * fidelity and use relaxed-SIMD FMA & laneselect for the large-edge HDR
     * compression branch and vector blending. */
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vi = wasm_v128_load(src->data + i);
        v128_t d = wasm_f32x4_sub(vi, vg);
        v128_t ad = wasm_f32x4_abs(d);
        v128_t sign = wasm_i32x4_relaxed_laneselect(
            wasm_f32x4_splat(1.0f), wasm_f32x4_splat(-1.0f),
            wasm_f32x4_ge(d, vzero)
        );

        /* Edge branch: g + sign * (beta * (|d| - sigma) + sigma) */
        v128_t edge_mag = wasm_f32x4_relaxed_madd(vbeta, wasm_f32x4_sub(ad, vsig), vsig);
        v128_t edge_val = wasm_f32x4_relaxed_madd(sign, edge_mag, vg);

        /* Detail branch: smooth rational boost approximating (|d|/sigma)^alpha */
        float tmp_d[4], tmp_e[4];
        wasm_v128_store(tmp_d, d);
        wasm_v128_store(tmp_e, edge_val);

        for (int k = 0; k < 4; k++) {
            float dk = tmp_d[k];
            float adk = dk < 0.0f ? -dk : dk;
            if (adk <= sigma_r) {
                float u = adk * inv_sigma;
                float boosted = sigma_r * powf(u + 1e-6f, alpha);
                /* Smoothly attenuate near 0 to avoid amplifying quantization noise */
                float w = u / (u + 0.03f);
                float val = (dk >= 0.0f ? 1.0f : -1.0f) * boosted * w + dk * (1.0f - w);
                dst->data[i + k] = g_ref + val;
            } else {
                dst->data[i + k] = tmp_e[k];
            }
        }
        (void)veps;
    }
    for (; i < n; i++) {
        float d = src->data[i] - g_ref;
        float ad = d < 0.0f ? -d : d;
        float s = d >= 0.0f ? 1.0f : -1.0f;
        if (ad <= sigma_r) {
            float u = ad * inv_sigma;
            float boosted = sigma_r * powf(u + 1e-6f, alpha);
            float w = u / (u + 0.03f);
            float val = s * boosted * w + d * (1.0f - w);
            dst->data[i] = g_ref + val;
        } else {
            dst->data[i] = g_ref + s * (beta * (ad - sigma_r) + sigma_r);
        }
    }
}

void llf_apply_fast(const FloatImage *log_luma, FloatImage *out_luma,
                    const LlfParams *params, LlfStats *stats) {
    const int w = log_luma->width;
    const int h = log_luma->height;
    const int n = w * h;
    const int K = params->num_samples;

    /* Find min/max input normalized log-luma using relaxed_min / relaxed_max */
    v128_t vmin = wasm_f32x4_splat(1e9f);
    v128_t vmax = wasm_f32x4_splat(-1e9f);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(log_luma->data + i);
        vmin = wasm_f32x4_relaxed_min(vmin, v);
        vmax = wasm_f32x4_relaxed_max(vmax, v);
    }
    float min_arr[4], max_arr[4];
    wasm_v128_store(min_arr, vmin);
    wasm_v128_store(max_arr, vmax);
    float g_min = min_arr[0], g_max = max_arr[0];
    for (int k = 1; k < 4; k++) {
        if (min_arr[k] < g_min) g_min = min_arr[k];
        if (max_arr[k] > g_max) g_max = max_arr[k];
    }
    for (; i < n; i++) {
        float v = log_luma->data[i];
        if (v < g_min) g_min = v;
        if (v > g_max) g_max = v;
    }

    const int levels = 5;
    Pyramid gauss_in;
    llf_build_gaussian(log_luma, &gauss_in, levels);

    /* Output Laplacian pyramid initialized to zero */
    Pyramid lap_out;
    lap_out.levels = levels;
    for (int l = 0; l < levels; l++) {
        lap_out.lvl[l] = llf_alloc_image(gauss_in.lvl[l].width, gauss_in.lvl[l].height);
    }
    /* Copy coarsest Gaussian residual compressed by beta toward mean */
    {
        int lw = gauss_in.lvl[levels - 1].width;
        int lh = gauss_in.lvl[levels - 1].height;
        int ln = lw * lh;
        float mean = 0.5f * (g_min + g_max);
        for (int p = 0; p < ln; p++) {
            float v = gauss_in.lvl[levels - 1].data[p];
            lap_out.lvl[levels - 1].data[p] = mean + params->beta * (v - mean);
        }
    }

    FloatImage remapped = llf_alloc_image(w, h);
    float step = (g_max - g_min) / (float)(K - 1);
    if (step < 1e-5f) step = 1e-5f;
    float inv_step = 1.0f / step;

    const v128_t vgmin = wasm_f32x4_splat(g_min);
    const v128_t vinv_step = wasm_f32x4_splat(inv_step);
    const v128_t vone = wasm_f32x4_splat(1.0f);
    const v128_t vzero = wasm_f32x4_splat(0.0f);

    /* Intensity-sampled pyramid stack accumulation */
    for (int k = 0; k < K; k++) {
        float g_k = g_min + (float)k * step;
        remap_image_for_sample(log_luma, &remapped, g_k, params->alpha, params->beta, params->sigma_r);

        Pyramid lap_k;
        llf_build_laplacian(&remapped, &lap_k, levels);

        const v128_t vk = wasm_f32x4_splat((float)k);

        for (int l = 0; l < levels - 1; l++) {
            int ln = lap_out.lvl[l].width * lap_out.lvl[l].height;
            const float *gptr = gauss_in.lvl[l].data;
            const float *lptr = lap_k.lvl[l].data;
            float *optr = lap_out.lvl[l].data;

            int p = 0;
            for (; p + 4 <= ln; p += 4) {
                v128_t gval = wasm_v128_load(gptr + p);
                v128_t pos = wasm_f32x4_mul(wasm_f32x4_sub(gval, vgmin), vinv_step);
                v128_t dist = wasm_f32x4_abs(wasm_f32x4_sub(pos, vk));
                v128_t wt = wasm_f32x4_relaxed_max(vzero, wasm_f32x4_sub(vone, dist));
                v128_t lk = wasm_v128_load(lptr + p);
                v128_t acc = wasm_v128_load(optr + p);
                acc = wasm_f32x4_relaxed_madd(wt, lk, acc);
                wasm_v128_store(optr + p, acc);
            }
            for (; p < ln; p++) {
                float pos = (gptr[p] - g_min) * inv_step;
                float dist = pos - (float)k;
                if (dist < 0.0f) dist = -dist;
                float wt = 1.0f - dist;
                if (wt > 0.0f) {
                    optr[p] += wt * lptr[p];
                }
            }
        }

        for (int l = 0; l < levels; l++) glorp_free(lap_k.lvl[l].data);
    }

    llf_collapse_laplacian(&lap_out, out_luma);

    /* Compute quality, micro-contrast enhancement & halo metrics */
    float o_min = 1e9f, o_max = -1e9f;
    float lc_in = 0.0f, lc_out = 0.0f;
    int micro_cnt = 0;
    for (int y = 1; y < h - 1; y++) {
        for (int x = 1; x < w - 1; x++) {
            int idx = y * w + x;
            float vin = log_luma->data[idx];
            float vout = out_luma->data[idx];
            if (vout < o_min) o_min = vout;
            if (vout > o_max) o_max = vout;

            float avg_in = 0.25f * (log_luma->data[idx - 1] + log_luma->data[idx + 1] +
                                    log_luma->data[idx - w] + log_luma->data[idx + w]);
            float avg_out = 0.25f * (out_luma->data[idx - 1] + out_luma->data[idx + 1] +
                                     out_luma->data[idx - w] + out_luma->data[idx + w]);
            float din = vin - avg_in;
            float dout = vout - avg_out;
            float adin = din < 0.0f ? -din : din;
            float adout = dout < 0.0f ? -dout : dout;
            if (adin >= 0.002f && adin <= 0.06f) {
                lc_in += adin;
                lc_out += adout;
                micro_cnt++;
            }
        }
    }
    float count = micro_cnt > 0 ? (float)micro_cnt : 1.0f;
    stats->input_dr = g_max - g_min;
    stats->output_dr = o_max - o_min;
    stats->mean_local_contrast_in = lc_in / count;
    stats->mean_local_contrast_out = lc_out / count;
    stats->halo_overshoot = (o_max > g_max ? o_max - g_max : 0.0f) +
                            (o_min < g_min ? g_min - o_min : 0.0f);

    glorp_free(remapped.data);
    for (int l = 0; l < levels; l++) {
        glorp_free(gauss_in.lvl[l].data);
        glorp_free(lap_out.lvl[l].data);
    }
}
