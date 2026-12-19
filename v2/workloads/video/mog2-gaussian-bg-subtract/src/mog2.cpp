#include "mog2.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void *p) noexcept { glorp_free(p); }

static inline float hsum3_f32x4(v128_t v) {
    float tmp[4];
    wasm_v128_store(tmp, v);
    return tmp[0] + tmp[1] + tmp[2];
}

Mog2Subtractor::Mog2Subtractor(int width, int height)
    : width_(width), height_(height), num_pixels_(width * height) {
    mixtures_ = new PixelMixture[num_pixels_];
    raw_mask_ = new uint8_t[num_pixels_];
    memset(mixtures_, 0, static_cast<size_t>(num_pixels_) * sizeof(PixelMixture));
    memset(raw_mask_, 0, static_cast<size_t>(num_pixels_));
}

Mog2Subtractor::~Mog2Subtractor() {
    delete[] mixtures_;
    delete[] raw_mask_;
}

int Mog2Subtractor::apply(const float *rgba_frame, uint8_t *mask_out, float learning_rate) {
    const float alpha = learning_rate;
    const float one_minus_alpha = 1.0f - alpha;
    const float prune_bias = alpha * CT_PRIOR;
    const v128_t rgb_mask = wasm_f32x4_make(1.0f, 1.0f, 1.0f, 0.0f);

    for (int i = 0; i < num_pixels_; ++i) {
        PixelMixture &pm = mixtures_[i];
        v128_t px = wasm_v128_load(rgba_frame + i * 4);
        px = wasm_f32x4_mul(px, rgb_mask);

        if (pm.num_modes == 0) {
            float rgb[4];
            wasm_v128_store(rgb, px);
            pm.num_modes = 1;
            pm.modes[0].mean_r = rgb[0];
            pm.modes[0].mean_g = rgb[1];
            pm.modes[0].mean_b = rgb[2];
            pm.modes[0].variance = VAR_INIT;
            pm.modes[0].weight = 1.0f;
            raw_mask_[i] = 0;
            continue;
        }

        int n = pm.num_modes;
        int match_idx = -1;
        bool is_bg = false;
        float weight_sum_before = 0.0f;

        // Evaluate Mahalanobis squared distance using SIMD128 f32x4
        for (int k = 0; k < n; ++k) {
            GaussianComponent &g = pm.modes[k];
            v128_t mean_v = wasm_f32x4_mul(wasm_v128_load(&g.mean_r), rgb_mask);
            v128_t diff = wasm_f32x4_sub(px, mean_v);
            v128_t sq = wasm_f32x4_mul(diff, diff);
            float dist2 = hsum3_f32x4(sq);
            float avg_dist2 = dist2 * (1.0f / 3.0f);

            // Check if component falls in background set before matching
            if (weight_sum_before < BG_RATIO && avg_dist2 < TB_THRESH * g.variance) {
                is_bg = true;
            }
            if (match_idx < 0 && avg_dist2 < TG_THRESH * g.variance) {
                match_idx = k;
            }
            weight_sum_before += g.weight;
        }

        // Zivkovic online EM weight update with Dirichlet prior pruning
        float total_w = 0.0f;
        int write_idx = 0;
        for (int k = 0; k < n; ++k) {
            GaussianComponent g = pm.modes[k];
            float m_k = (k == match_idx) ? 1.0f : 0.0f;
            float new_w = one_minus_alpha * g.weight + alpha * m_k - prune_bias;

            if (k == match_idx) {
                float rho = alpha / (g.weight > 0.05f ? g.weight : 0.05f);
                if (rho > 0.5f) rho = 0.5f;
                v128_t mean_v = wasm_f32x4_mul(wasm_v128_load(&g.mean_r), rgb_mask);
                v128_t diff = wasm_f32x4_sub(px, mean_v);
                v128_t rho_v = wasm_f32x4_splat(rho);
                v128_t new_mean = wasm_f32x4_add(mean_v, wasm_f32x4_mul(rho_v, diff));
                float d2 = hsum3_f32x4(wasm_f32x4_mul(diff, diff)) * (1.0f / 3.0f);
                float new_var = g.variance + rho * (d2 - g.variance);
                if (new_var < VAR_MIN) new_var = VAR_MIN;
                if (new_var > VAR_MAX) new_var = VAR_MAX;

                float tmp[4];
                wasm_v128_store(tmp, new_mean);
                g.mean_r = tmp[0];
                g.mean_g = tmp[1];
                g.mean_b = tmp[2];
                g.variance = new_var;
            }

            if (new_w > 0.0f) {
                g.weight = new_w;
                pm.modes[write_idx++] = g;
                total_w += new_w;
            }
        }

        // If no mode matched, insert new Gaussian mode (evicting weakest if at K=5)
        if (match_idx < 0) {
            float rgb[4];
            wasm_v128_store(rgb, px);
            GaussianComponent fresh{};
            fresh.mean_r = rgb[0];
            fresh.mean_g = rgb[1];
            fresh.mean_b = rgb[2];
            fresh.variance = VAR_INIT;
            fresh.weight = alpha;

            if (write_idx < MOG2_MAX_K) {
                pm.modes[write_idx++] = fresh;
                total_w += fresh.weight;
            } else {
                total_w = total_w - pm.modes[MOG2_MAX_K - 1].weight + fresh.weight;
                pm.modes[MOG2_MAX_K - 1] = fresh;
            }
        }

        pm.num_modes = static_cast<uint8_t>(write_idx);

        // Normalize weights & insertion sort by weight / sqrt(variance) descending
        float inv_w = (total_w > 1e-6f) ? (1.0f / total_w) : 1.0f;
        for (int k = 0; k < write_idx; ++k) {
            pm.modes[k].weight *= inv_w;
        }
        for (int k = 1; k < write_idx; ++k) {
            GaussianComponent key = pm.modes[k];
            float key_fit = key.weight / sqrtf(key.variance);
            int j = k - 1;
            while (j >= 0) {
                float j_fit = pm.modes[j].weight / sqrtf(pm.modes[j].variance);
                if (j_fit >= key_fit) break;
                pm.modes[j + 1] = pm.modes[j];
                --j;
            }
            pm.modes[j + 1] = key;
        }

        // Classify pixel: background (0), shadow (127), or foreground (255)
        if (is_bg) {
            raw_mask_[i] = 0;
        } else {
            bool is_shadow = false;
            float w_acc = 0.0f;
            float px_arr[4];
            wasm_v128_store(px_arr, px);
            float px_norm2 = px_arr[0] * px_arr[0] + px_arr[1] * px_arr[1] + px_arr[2] * px_arr[2];

            for (int k = 0; k < write_idx && w_acc < BG_RATIO; ++k) {
                const GaussianComponent &g = pm.modes[k];
                float m_norm2 = g.mean_r * g.mean_r + g.mean_g * g.mean_g + g.mean_b * g.mean_b;
                if (m_norm2 > 25.0f) {
                    float dot = px_arr[0] * g.mean_r + px_arr[1] * g.mean_g + px_arr[2] * g.mean_b;
                    float scale = dot / m_norm2;
                    if (scale >= SHADOW_TAU && scale <= 0.96f) {
                        float orth2 = px_norm2 - scale * dot;
                        if (orth2 < 4.5f * g.variance) {
                            is_shadow = true;
                            break;
                        }
                    }
                }
                w_acc += g.weight;
            }
            raw_mask_[i] = is_shadow ? 127 : 255;
        }
    }

    // Bulk-memory copy baseline, then 3x3 morphological majority filter on foreground
    memcpy(mask_out, raw_mask_, static_cast<size_t>(num_pixels_));
    int fg_count = 0;
    for (int y = 1; y < height_ - 1; ++y) {
        for (int x = 1; x < width_ - 1; ++x) {
            int idx = y * width_ + x;
            uint8_t c = raw_mask_[idx];
            if (c == 255) {
                int neighbors = 0;
                for (int dy = -1; dy <= 1; ++dy) {
                    for (int dx = -1; dx <= 1; ++dx) {
                        if (raw_mask_[(y + dy) * width_ + (x + dx)] == 255) {
                            ++neighbors;
                        }
                    }
                }
                if (neighbors < 4) {
                    mask_out[idx] = 0;
                } else {
                    ++fg_count;
                }
            }
        }
    }
    return fg_count;
}

uint32_t Mog2Subtractor::total_active_modes() const {
    uint32_t sum = 0;
    for (int i = 0; i < num_pixels_; ++i) {
        sum += mixtures_[i].num_modes;
    }
    return sum;
}
