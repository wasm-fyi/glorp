#include "kcf.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static void build_gaussian_label_fft(Fft2DPlan *plan, float output_sigma, kiss_fft_cpx *y_hat_out) {
    const float inv_2s2 = -0.5f / (output_sigma * output_sigma);
    for (int y = 0; y < KCF_N; y++) {
        int dy = (y <= KCF_N / 2) ? y : (y - KCF_N);
        for (int x = 0; x < KCF_N; x++) {
            int dx = (x <= KCF_N / 2) ? x : (x - KCF_N);
            float r2 = (float)(dx * dx + dy * dy);
            plan->tmp_in[y * KCF_N + x].r = expf(r2 * inv_2s2);
            plan->tmp_in[y * KCF_N + x].i = 0.0f;
        }
    }
    kiss_fftnd(plan->fwd, plan->tmp_in, y_hat_out);
}

static void solve_ridge_alpha(const kiss_fft_cpx *y_hat, const kiss_fft_cpx *k_hat,
                              float lambda, kiss_fft_cpx *alpha_out) {
    for (int i = 0; i < KCF_AREA; i++) {
        float denom_r = k_hat[i].r + lambda;
        float denom_i = k_hat[i].i;
        float d2 = denom_r * denom_r + denom_i * denom_i + 1e-12f;
        alpha_out[i].r = (y_hat[i].r * denom_r + y_hat[i].i * denom_i) / d2;
        alpha_out[i].i = (y_hat[i].i * denom_r - y_hat[i].r * denom_i) / d2;
    }
}

void kcf_init(KcfTracker *tr, Fft2DPlan *plan, const float *frame0, const BBox &init_box) {
    tr->padding = 1.5f;
    tr->lambda = 1e-4f;
    tr->sigma = 0.5f;
    tr->interp_factor = 0.025f;
    tr->output_sigma_factor = 0.1f;
    tr->roi = init_box;

    tr->hann_2d = (float *)glorp_malloc(KCF_AREA * sizeof(float));
    tr->x_model = (float *)glorp_malloc(KCF_FEAT_LEN * sizeof(float));
    tr->x_hat = (kiss_fft_cpx *)glorp_malloc(KCF_FEAT_LEN * sizeof(kiss_fft_cpx));
    tr->y_hat = (kiss_fft_cpx *)glorp_malloc(KCF_AREA * sizeof(kiss_fft_cpx));
    tr->alpha_hat = (kiss_fft_cpx *)glorp_malloc(KCF_AREA * sizeof(kiss_fft_cpx));
    tr->scratch_patch = (float *)glorp_malloc(KCF_AREA * sizeof(float));
    tr->scratch_feat = (float *)glorp_malloc(KCF_FEAT_LEN * sizeof(float));
    tr->z_hat = (kiss_fft_cpx *)glorp_malloc(KCF_FEAT_LEN * sizeof(kiss_fft_cpx));
    tr->k_hat = (kiss_fft_cpx *)glorp_malloc(KCF_AREA * sizeof(kiss_fft_cpx));
    tr->resp_cpx = (kiss_fft_cpx *)glorp_malloc(KCF_AREA * sizeof(kiss_fft_cpx));
    tr->resp_real = (float *)glorp_malloc(KCF_AREA * sizeof(float));

    build_hann_window_2d(tr->hann_2d);
    float out_sigma = sqrtf((float)KCF_AREA) * tr->output_sigma_factor / (1.0f + tr->padding);
    build_gaussian_label_fft(plan, out_sigma, tr->y_hat);

    extract_windowed_features(frame0, tr->roi, tr->padding, tr->hann_2d,
                              tr->scratch_patch, tr->x_model);
    fft2d_forward_channels(plan, tr->x_model, KCF_CHANNELS, tr->x_hat);
    gaussian_correlation_fft(plan, tr->x_model, tr->x_hat, tr->x_model, tr->x_hat,
                             tr->sigma, tr->k_hat, tr->resp_cpx);
    solve_ridge_alpha(tr->y_hat, tr->k_hat, tr->lambda, tr->alpha_hat);
}

static float subpixel_offset(float left, float center, float right) {
    float denom = 2.0f * center - left - right;
    if (denom <= 1e-6f) return 0.0f;
    float d = 0.5f * (right - left) / denom;
    if (d < -0.5f) d = -0.5f;
    if (d > 0.5f) d = 0.5f;
    return d;
}

float kcf_update(KcfTracker *tr, Fft2DPlan *plan, const float *frame, float *psr_out) {
    static const float scales[3] = {0.96f, 1.0f, 1.04f};
    static const float scale_penalties[3] = {0.985f, 1.0f, 0.985f};

    float best_score = -1e9f;
    int best_scale_idx = 1;
    int best_px = 0;
    int best_py = 0;
    float best_dx_sub = 0.0f;
    float best_dy_sub = 0.0f;
    float best_psr = 0.0f;

    for (int s = 0; s < 3; s++) {
        BBox cand = tr->roi;
        cand.w *= scales[s];
        cand.h *= scales[s];

        extract_windowed_features(frame, cand, tr->padding, tr->hann_2d,
                                  tr->scratch_patch, tr->scratch_feat);
        fft2d_forward_channels(plan, tr->scratch_feat, KCF_CHANNELS, tr->z_hat);
        gaussian_correlation_fft(plan, tr->x_model, tr->x_hat, tr->scratch_feat, tr->z_hat,
                                 tr->sigma, tr->k_hat, tr->resp_cpx);

        /* Multiply alpha_hat * k_hat in Fourier domain */
        for (int i = 0; i < KCF_AREA; i++) {
            float ar = tr->alpha_hat[i].r, ai = tr->alpha_hat[i].i;
            float kr = tr->k_hat[i].r, ki = tr->k_hat[i].i;
            tr->resp_cpx[i].r = ar * kr - ai * ki;
            tr->resp_cpx[i].i = ar * ki + ai * kr;
        }
        kiss_fftnd(plan->inv, tr->resp_cpx, plan->tmp_out);

        const float inv_area = 1.0f / (float)KCF_AREA;
        float peak = -1e9f;
        int peak_idx = 0;
        for (int i = 0; i < KCF_AREA; i++) {
            float v = plan->tmp_out[i].r * inv_area;
            tr->resp_real[i] = v;
            if (v > peak) {
                peak = v;
                peak_idx = i;
            }
        }

        int py = peak_idx / KCF_N;
        int px = peak_idx % KCF_N;

        /* Compute Peak-to-Sidelobe Ratio (PSR) excluding 7x7 window around peak */
        float sl_sum = 0.0f;
        float sl_sq = 0.0f;
        int sl_cnt = 0;
        for (int y = 0; y < KCF_N; y++) {
            int dy = abs(y - py);
            if (dy > KCF_N / 2) dy = KCF_N - dy;
            for (int x = 0; x < KCF_N; x++) {
                int dx = abs(x - px);
                if (dx > KCF_N / 2) dx = KCF_N - dx;
                if (dx > 3 || dy > 3) {
                    float val = tr->resp_real[y * KCF_N + x];
                    sl_sum += val;
                    sl_sq += val * val;
                    sl_cnt++;
                }
            }
        }
        float sl_mean = sl_sum / (float)sl_cnt;
        float sl_var = (sl_sq / (float)sl_cnt) - sl_mean * sl_mean;
        float sl_std = sqrtf((sl_var > 1e-10f) ? sl_var : 1e-10f);
        float psr = (peak - sl_mean) / sl_std;

        float weighted_peak = peak * scale_penalties[s];
        if (weighted_peak > best_score) {
            best_score = weighted_peak;
            best_scale_idx = s;
            best_px = px;
            best_py = py;
            best_psr = psr;

            int xm = (px + KCF_N - 1) % KCF_N;
            int xp = (px + 1) % KCF_N;
            int ym = (py + KCF_N - 1) % KCF_N;
            int yp = (py + 1) % KCF_N;
            best_dx_sub = subpixel_offset(tr->resp_real[py * KCF_N + xm], peak, tr->resp_real[py * KCF_N + xp]);
            best_dy_sub = subpixel_offset(tr->resp_real[ym * KCF_N + px], peak, tr->resp_real[yp * KCF_N + px]);
        }
    }

    float disp_x = (float)((best_px <= KCF_N / 2) ? best_px : (best_px - KCF_N)) + best_dx_sub;
    float disp_y = (float)((best_py <= KCF_N / 2) ? best_py : (best_py - KCF_N)) + best_dy_sub;

    float chosen_scale = scales[best_scale_idx];
    tr->roi.w *= chosen_scale;
    tr->roi.h *= chosen_scale;

    float cell_w = tr->roi.w * (1.0f + tr->padding) / (float)KCF_N;
    float cell_h = tr->roi.h * (1.0f + tr->padding) / (float)KCF_N;
    /* Sign: peak in cross-correlation X * conj(Z) at shift +d means Z moved by -d relative to X */
    tr->roi.cx -= disp_x * cell_w;
    tr->roi.cy -= disp_y * cell_h;

    *psr_out = best_psr;

    /* Online template & dual ridge regression update when confidence (PSR) is healthy */
    if (best_psr > 5.0f) {
        extract_windowed_features(frame, tr->roi, tr->padding, tr->hann_2d,
                                  tr->scratch_patch, tr->scratch_feat);
        fft2d_forward_channels(plan, tr->scratch_feat, KCF_CHANNELS, tr->z_hat);
        gaussian_correlation_fft(plan, tr->scratch_feat, tr->z_hat, tr->scratch_feat, tr->z_hat,
                                 tr->sigma, tr->k_hat, tr->resp_cpx);

        /* Store new alpha in resp_cpx temporarily */
        solve_ridge_alpha(tr->y_hat, tr->k_hat, tr->lambda, tr->resp_cpx);

        const float eta = tr->interp_factor;
        const float one_m_eta = 1.0f - eta;
        const v128_t v_eta = wasm_f32x4_splat(eta);
        const v128_t v_one_m = wasm_f32x4_splat(one_m_eta);

        for (int i = 0; i < KCF_FEAT_LEN; i += 4) {
            v128_t xm = wasm_v128_load(&tr->x_model[i]);
            v128_t zm = wasm_v128_load(&tr->scratch_feat[i]);
            v128_t upd = wasm_f32x4_relaxed_madd(v_eta, zm, wasm_f32x4_mul(v_one_m, xm));
            wasm_v128_store(&tr->x_model[i], upd);
        }
        fft2d_forward_channels(plan, tr->x_model, KCF_CHANNELS, tr->x_hat);

        for (int i = 0; i < KCF_AREA; i++) {
            tr->alpha_hat[i].r = one_m_eta * tr->alpha_hat[i].r + eta * tr->resp_cpx[i].r;
            tr->alpha_hat[i].i = one_m_eta * tr->alpha_hat[i].i + eta * tr->resp_cpx[i].i;
        }
    }

    return best_score;
}

float compute_bbox_iou(const BBox &a, const BBox &b) {
    float ax1 = a.cx - 0.5f * a.w, ay1 = a.cy - 0.5f * a.h;
    float ax2 = a.cx + 0.5f * a.w, ay2 = a.cy + 0.5f * a.h;
    float bx1 = b.cx - 0.5f * b.w, by1 = b.cy - 0.5f * b.h;
    float bx2 = b.cx + 0.5f * b.w, by2 = b.cy + 0.5f * b.h;

    float ix1 = (ax1 > bx1) ? ax1 : bx1;
    float iy1 = (ay1 > by1) ? ay1 : by1;
    float ix2 = (ax2 < bx2) ? ax2 : bx2;
    float iy2 = (ay2 < by2) ? ay2 : by2;

    float iw = ix2 - ix1;
    float ih = iy2 - iy1;
    if (iw <= 0.0f || ih <= 0.0f) return 0.0f;
    float inter = iw * ih;
    float uni = a.w * a.h + b.w * b.h - inter;
    return (uni > 0.0f) ? (inter / uni) : 0.0f;
}
