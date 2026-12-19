#include "espcn.hpp"

namespace espcn {

void init_espcn_weights(EspcnModel& m) {
    /* Layer 1: 32 steerable directional Gabor + edge + Laplacian filters (5x5) */
    for (int oc = 0; oc < kC1; ++oc) {
        float theta = static_cast<float>(oc % 8) * (3.14159265f / 8.0f);
        float freq = 0.55f + 0.25f * static_cast<float>((oc / 8) % 2);
        float phase = (oc >= 16) ? 1.5707963f : 0.0f;
        float ct = cosf(theta), st = sinf(theta);

        float mean = 0.0f;
        float l1 = 0.0f;
        for (int ky = -2; ky <= 2; ++ky) {
            for (int kx = -2; kx <= 2; ++kx) {
                float u = static_cast<float>(kx) * ct + static_cast<float>(ky) * st;
                float v = -static_cast<float>(kx) * st + static_cast<float>(ky) * ct;
                float env = expf(-(u * u + v * v) / 3.2f);
                float val = env * cosf(freq * u * 2.2f + phase);
                m.w1[oc][(ky + 2) * 5 + (kx + 2)] = val;
                mean += val;
            }
        }
        /* Zero-mean high-pass / directional edge bank */
        mean /= 25.0f;
        for (int i = 0; i < 25; ++i) {
            m.w1[oc][i] -= mean;
            l1 += fabsf(m.w1[oc][i]);
        }
        float norm = (l1 > 1e-4f) ? (1.6f / l1) : 1.0f;
        for (int i = 0; i < 25; ++i) m.w1[oc][i] *= norm;
        m.b1[oc] = 0.02f;
    }

    /* Layer 2: 3x3x32 -> 16 directional feature combiners quantized to int8 */
    for (int oc = 0; oc < kC2; ++oc) {
        float raw[9 * kC1];
        float max_abs = 1e-5f;
        int pref_dir = oc % 8;
        int is_sharp = (oc >= 8) ? 1 : 0;

        for (int ky = -1; ky <= 1; ++ky) {
            for (int kx = -1; kx <= 1; ++kx) {
                int kidx = (ky + 1) * 3 + (kx + 1);
                float spatial = (kx == 0 && ky == 0) ? 1.0f : (is_sharp ? -0.10f : 0.14f);
                for (int ic = 0; ic < kC1; ++ic) {
                    int ic_dir = ic % 8;
                    int d = (ic_dir - pref_dir + 8) % 8;
                    float align = (d == 0) ? 0.85f : ((d == 1 || d == 7) ? 0.35f : -0.12f);
                    if (ic >= 16) align *= 0.7f;
                    float val = spatial * align;
                    raw[kidx * kC1 + ic] = val;
                    if (fabsf(val) > max_abs) max_abs = fabsf(val);
                }
            }
        }

        m.w2_scale[oc] = max_abs / 120.0f;
        float inv_s = 120.0f / max_abs;
        for (int i = 0; i < 9 * kC1; ++i) {
            float v = raw[i] * inv_s;
            int q = static_cast<int>(v >= 0.0f ? v + 0.5f : v - 0.5f);
            if (q > 127) q = 127;
            if (q < -127) q = -127;
            m.w2_i8[oc][i] = static_cast<int8_t>(q);
        }
        m.b2[oc] = 0.01f;
    }

    /* Layer 3: 3x3x16 -> 9 sub-pixel phase filters (phase offset dy*3 + dx) */
    for (int oc = 0; oc < kC3; ++oc) {
        int py = oc / 3; // 0, 1, 2
        int px = oc % 3; // 0, 1, 2
        float ox = (static_cast<float>(px) - 1.0f) * 0.3333333f;
        float oy = (static_cast<float>(py) - 1.0f) * 0.3333333f;

        for (int ky = -1; ky <= 1; ++ky) {
            for (int kx = -1; kx <= 1; ++kx) {
                int kidx = (ky + 1) * 3 + (kx + 1);
                float dx = static_cast<float>(kx) - ox;
                float dy = static_cast<float>(ky) - oy;
                float phase_w = expf(-(dx * dx + dy * dy) / 0.85f);
                float center_boost = (kx == 0 && ky == 0) ? 1.15f : -0.15f;

                for (int ic = 0; ic < kC2; ++ic) {
                    float dir_ang = static_cast<float>(ic % 8) * (3.14159265f / 8.0f);
                    float proj = dx * cosf(dir_ang) + dy * sinf(dir_ang);
                    float w = 0.045f * phase_w * (center_boost + 0.45f * cosf(proj * 2.2f));
                    m.w3[oc][kidx * kC2 + ic] = w;
                }
            }
        }
        m.b3[oc] = 0.0f;
    }
}

} // namespace espcn
