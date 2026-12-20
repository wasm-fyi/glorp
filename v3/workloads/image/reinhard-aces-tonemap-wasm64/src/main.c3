module glorp::main;

import glorp::tonemap;

alias Float4 = float[<4>];

const uint W = tonemap::IMG_W;
const uint H = tonemap::IMG_H;
const uint N = tonemap::PIXELS;
const uint V = tonemap::VECS;

Float4[V] g_hdr_r;
Float4[V] g_hdr_g;
Float4[V] g_hdr_b;
float[N] g_luma_buf;
float[N] g_luma_tmp;
Float4[V] g_luma_local;

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
    ulong x = h;
    ulong w = v;
    for (int i = 0; i < 8; i++) {
        x = (x ^ (w & 0xFFul)) * 1099511628211ul;
        w >>= 8;
    }
    return x;
}

fn void synthesize_hdr_scene() {
    uint state = 0x9E3779B9u;
    float* pr = (float*)&g_hdr_r[0];
    float* pg = (float*)&g_hdr_g[0];
    float* pb = (float*)&g_hdr_b[0];

    for (uint y = 0; y < H; y++) {
        float v = (float)y / (float)(H - 1);
        for (uint x = 0; x < W; x++) {
            float u = (float)x / (float)(W - 1);
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            float jitter = (float)(state & 0xFFu) * (1.0f / 65536.0f);

            float r = 0.02f + 0.15f * (1.0f - v);
            float g = 0.04f + 0.28f * (1.0f - v);
            float b = 0.09f + 0.65f * (1.0f - v);

            float dx_sun = u - 0.28f;
            float dy_sun = v - 0.26f;
            float d2_sun = dx_sun * dx_sun + dy_sun * dy_sun;
            if (d2_sun < 0.004f) {
                float core = 420.0f * (1.0f - d2_sun * 200.0f);
                if (core < 0.0f) core = 0.0f;
                r += core * 1.10f;
                g += core * 0.96f;
                b += core * 0.72f;
            } else {
                float halo = 2.4f / (0.015f + d2_sun * 18.0f);
                r += halo * 1.05f;
                g += halo * 0.78f;
                b += halo * 0.45f;
            }

            if (v > 0.55f) {
                float gx = (u * 12.0f) - (float)(int)(u * 12.0f);
                float gy = (v * 8.0f) - (float)(int)(v * 8.0f);
                float checker = (((int)(u * 8.0f) + (int)(v * 8.0f)) & 1) == 0 ? 0.08f : 0.004f;
                r = checker * 0.9f + jitter;
                g = checker * 1.0f + jitter;
                b = checker * 1.1f + jitter;

                if (x > 54u && x < 76u && y > 40u && y < 54u) {
                    float pulse = 18.0f * (1.0f - (gx - 0.5f) * (gx - 0.5f) - (gy - 0.5f) * (gy - 0.5f));
                    r += 0.25f * pulse;
                    g += 1.45f * pulse;
                    b += 2.20f * pulse;
                }
            }

            uint idx = y * W + x;
            pr[idx] = r + jitter;
            pg[idx] = g + jitter;
            pb[idx] = b + jitter;
        }
    }
}

fn void compute_local_luminance_5x5() {
    for (int y = 0; y < (int)H; y++) {
        int row = y * (int)W;
        for (int x = 0; x < (int)W; x++) {
            int xm2 = x - 2 < 0 ? 0 : x - 2;
            int xm1 = x - 1 < 0 ? 0 : x - 1;
            int xp1 = x + 1 >= (int)W ? (int)W - 1 : x + 1;
            int xp2 = x + 2 >= (int)W ? (int)W - 1 : x + 2;
            float acc = g_luma_buf[row + xm2]
                + 4.0f * g_luma_buf[row + xm1]
                + 6.0f * g_luma_buf[row + x]
                + 4.0f * g_luma_buf[row + xp1]
                + g_luma_buf[row + xp2];
            g_luma_tmp[row + x] = acc * 0.0625f;
        }
    }
    float* pl = (float*)&g_luma_local[0];
    for (int y = 0; y < (int)H; y++) {
        int ym2 = y - 2 < 0 ? 0 : y - 2;
        int ym1 = y - 1 < 0 ? 0 : y - 1;
        int yp1 = y + 1 >= (int)H ? (int)H - 1 : y + 1;
        int yp2 = y + 2 >= (int)H ? (int)H - 1 : y + 2;
        for (int x = 0; x < (int)W; x++) {
            float acc = g_luma_tmp[ym2 * (int)W + x]
                + 4.0f * g_luma_tmp[ym1 * (int)W + x]
                + 6.0f * g_luma_tmp[y * (int)W + x]
                + 4.0f * g_luma_tmp[yp1 * (int)W + x]
                + g_luma_tmp[yp2 * (int)W + x];
            pl[y * (int)W + x] = acc * 0.0625f;
        }
    }
}

fn ulong benchmark() @export("benchmark") {
    synthesize_hdr_scene();

    Float4* pv_lum = (Float4*)&g_luma_buf[0];
    float log_sum = 0.0f;
    float max_lum = 0.0f;
    for (uint i = 0; i < V; i++) {
        Float4 lum = tonemap::luminance_v4(g_hdr_r[i], g_hdr_g[i], g_hdr_b[i]);
        pv_lum[i] = lum;
        for (int k = 0; k < 4; k++) {
            float lv = lum[k];
            if (lv > max_lum) max_lum = lv;
            log_sum += tonemap::fast_log(0.0001f + lv);
        }
    }

    float avg_lum = tonemap::fast_exp(log_sum / (float)N);
    float key_scale = 0.18f / (avg_lum > 1e-4f ? avg_lum : 1e-4f);
    float inv_lwhite2 = 1.0f / (16.0f * 16.0f);

    compute_local_luminance_5x5();

    ulong hash = 14695981039346656037ul;
    Float4 diff_rg_ac = { 0.0f, 0.0f, 0.0f, 0.0f };
    Float4 diff_uc_ac = { 0.0f, 0.0f, 0.0f, 0.0f };

    for (uint i = 0; i < V; i++) {
        Float4 r = g_hdr_r[i];
        Float4 g = g_hdr_g[i];
        Float4 b = g_hdr_b[i];
        Float4 lum = pv_lum[i];

        Float4 rg_r; Float4 rg_g; Float4 rg_b;
        Float4 rl_r; Float4 rl_g; Float4 rl_b;
        Float4 uc_r; Float4 uc_g; Float4 uc_b;
        Float4 ac_r; Float4 ac_g; Float4 ac_b;

        tonemap::tonemap_reinhard_4px(r, g, b, lum, key_scale, inv_lwhite2, &rg_r, &rg_g, &rg_b);
        tonemap::tonemap_reinhard_4px(r, g, b, g_luma_local[i], key_scale, inv_lwhite2, &rl_r, &rl_g, &rl_b);
        tonemap::tonemap_uncharted2_4px(r, g, b, key_scale * 0.85f, &uc_r, &uc_g, &uc_b);
        tonemap::tonemap_aces_4px(r, g, b, key_scale * 0.85f, &ac_r, &ac_g, &ac_b);

        diff_rg_ac += tonemap::abs_v4(rg_r - ac_r) + tonemap::abs_v4(rg_g - ac_g) + tonemap::abs_v4(rg_b - ac_b);
        diff_uc_ac += tonemap::abs_v4(uc_r - ac_r) + tonemap::abs_v4(uc_g - ac_g) + tonemap::abs_v4(uc_b - ac_b);

        ulong p_rg = tonemap::pack_rgb8_4px(rg_r, rg_g, rg_b);
        ulong p_rl = tonemap::pack_rgb8_4px(rl_r, rl_g, rl_b);
        ulong p_uc = tonemap::pack_rgb8_4px(uc_r, uc_g, uc_b);
        ulong p_ac = tonemap::pack_rgb8_4px(ac_r, ac_g, ac_b);

        hash = fnv1a_u64(hash, p_rg ^ (p_rl * 0x9E3779B97F4A7C15ul));
        hash = fnv1a_u64(hash, p_uc ^ (p_ac * 0xBF58476D1CE4E5B9ul));
    }

    float total_rg_ac = diff_rg_ac[0] + diff_rg_ac[1] + diff_rg_ac[2] + diff_rg_ac[3];
    float total_uc_ac = diff_uc_ac[0] + diff_uc_ac[1] + diff_uc_ac[2] + diff_uc_ac[3];
    hash = fnv1a_u64(hash, (ulong)(total_rg_ac * 1000.0f));
    hash = fnv1a_u64(hash, (ulong)(total_uc_ac * 1000.0f));
    hash = fnv1a_u64(hash, (ulong)(max_lum * 100.0f));
    return hash;
}
