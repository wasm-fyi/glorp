module optics;

const int FRAME_W = 128;
const int FRAME_H = 96;
const int FRAME_BYTES = FRAME_W * FRAME_H * 4;
const int LUT_SIZE = 256;

struct LensOptics {
    float[LUT_SIZE] falloff_lut;
    float[LUT_SIZE] inv_falloff_lut;
    float scale_r;
    float scale_b;
    float ca2_r;
    float ca2_b;
    float cx;
    float cy;
    float inv_max_r2;
}

struct OpticsStats {
    ulong chroma_fringe_sum;
    ulong luma_sum;
    uint clamped_pixels;
}

fn float fclamp(float v, float lo, float hi) @inline {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn int iclamp_byte(float v) @inline {
    int iv = (int)(v + 0.5f);
    if (iv < 0) return 0;
    if (iv > 255) return 255;
    return iv;
}

fn void build_optics_lut(
    LensOptics* opt,
    int w,
    int h,
    float k1,
    float k2,
    float cos4_strength,
    float scale_r,
    float scale_b,
    float ca2_r,
    float ca2_b
) {
    opt.cx = (float)(w - 1) * 0.5f;
    opt.cy = (float)(h - 1) * 0.5f;
    float max_r2 = opt.cx * opt.cx + opt.cy * opt.cy;
    opt.inv_max_r2 = max_r2 > 0.0f ? (1.0f / max_r2) : 1.0f;
    opt.scale_r = scale_r;
    opt.scale_b = scale_b;
    opt.ca2_r = ca2_r;
    opt.ca2_b = ca2_b;

    for (int i = 0; i < LUT_SIZE; i++) {
        float r2 = (float)i / (float)(LUT_SIZE - 1);
        float r4 = r2 * r2;
        // Natural cos^4(theta) optical falloff approximated via 1 / (1 + c * r2)^2
        float cos_denom = 1.0f + cos4_strength * r2;
        float cos4 = 1.0f / (cos_denom * cos_denom);
        // Polynomial Brown-Conrady radial attenuation
        float poly = 1.0f + k1 * r2 + k2 * r4;
        float gain = fclamp(cos4 * poly, 0.12f, 1.05f);
        opt.falloff_lut[i] = gain;
        opt.inv_falloff_lut[i] = fclamp(1.0f / gain, 0.90f, 6.0f);
    }
}

fn float lut_lookup(float* lut, float r2_norm) @inline {
    float pos = fclamp(r2_norm, 0.0f, 1.0f) * (float)(LUT_SIZE - 1);
    int idx = (int)pos;
    if (idx >= LUT_SIZE - 1) return lut[LUT_SIZE - 1];
    float t = pos - (float)idx;
    return lut[idx] * (1.0f - t) + lut[idx + 1] * t;
}

fn float sample_channel_bilinear(char* img, int w, int h, float fx, float fy, int chan_offset) @inline {
    float cx = fclamp(fx, 0.0f, (float)(w - 1));
    float cy = fclamp(fy, 0.0f, (float)(h - 1));
    int x0 = (int)cx;
    int y0 = (int)cy;
    int x1 = x0 + 1 < w ? x0 + 1 : w - 1;
    int y1 = y0 + 1 < h ? y0 + 1 : h - 1;
    float tx = cx - (float)x0;
    float ty = cy - (float)y0;

    int stride = w * 4;
    int p00 = y0 * stride + x0 * 4 + chan_offset;
    int p10 = y0 * stride + x1 * 4 + chan_offset;
    int p01 = y1 * stride + x0 * 4 + chan_offset;
    int p11 = y1 * stride + x1 * 4 + chan_offset;

    float top = (float)(uint)img[p00] * (1.0f - tx) + (float)(uint)img[p10] * tx;
    float bot = (float)(uint)img[p01] * (1.0f - tx) + (float)(uint)img[p11] * tx;
    return top * (1.0f - ty) + bot * ty;
}

fn OpticsStats apply_vignette_ca(char* src, char* dst, int w, int h, LensOptics* opt, int correct_mode) {
    OpticsStats stats = {};
    float* lut = correct_mode != 0 ? &opt.inv_falloff_lut[0] : &opt.falloff_lut[0];
    float sr = correct_mode != 0 ? (1.0f / opt.scale_r) : opt.scale_r;
    float sb = correct_mode != 0 ? (1.0f / opt.scale_b) : opt.scale_b;
    float c2r = correct_mode != 0 ? -opt.ca2_r : opt.ca2_r;
    float c2b = correct_mode != 0 ? -opt.ca2_b : opt.ca2_b;

    int stride = w * 4;
    for (int y = 0; y < h; y++) {
        float dy = (float)y - opt.cy;
        float dy2 = dy * dy;
        int row_off = y * stride;

        for (int x = 0; x < w; x++) {
            float dx = (float)x - opt.cx;
            float r2_norm = (dx * dx + dy2) * opt.inv_max_r2;
            float gain = lut_lookup(lut, r2_norm);

            float mr = sr + c2r * r2_norm;
            float mb = sb + c2b * r2_norm;

            float rx = opt.cx + dx * mr;
            float ry = opt.cy + dy * mr;
            float bx = opt.cx + dx * mb;
            float by = opt.cy + dy * mb;

            float r_sample = sample_channel_bilinear(src, w, h, rx, ry, 0);
            float g_sample = (float)(uint)src[row_off + x * 4 + 1];
            float b_sample = sample_channel_bilinear(src, w, h, bx, by, 2);

            float rf = r_sample * gain;
            float gf = g_sample * gain;
            float bf = b_sample * gain;

            if (rf > 255.0f || gf > 255.0f || bf > 255.0f) {
                stats.clamped_pixels++;
            }

            int r_out = iclamp_byte(rf);
            int g_out = iclamp_byte(gf);
            int b_out = iclamp_byte(bf);

            int p = row_off + x * 4;
            dst[p + 0] = (char)r_out;
            dst[p + 1] = (char)g_out;
            dst[p + 2] = (char)b_out;
            dst[p + 3] = 255;

            int diff_rb = r_out - b_out;
            if (diff_rb < 0) diff_rb = -diff_rb;
            stats.chroma_fringe_sum += (ulong)diff_rb;
            stats.luma_sum += (ulong)(r_out + g_out + b_out);
        }
    }
    return stats;
}

fn void synth_test_frame(char* dst, int w, int h, int frame_idx) {
    int phase = frame_idx * 5;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int dx = x - (w / 2);
            int dy = y - (h / 2);
            int r2 = dx * dx + dy * dy;

            // Neutral grayscale resolution target (R=G=B) with crisp edges & radial spokes
            int val = 128;
            if (x < w / 2 && y < h / 2) {
                // High-contrast slanted grid
                int bar = ((x * 3 + y * 2 + phase) >> 3) & 1;
                val = bar != 0 ? 232 : 36;
            } else if (x >= w / 2 && y < h / 2) {
                // Concentric rings
                int ring = ((r2 + phase * 19) >> 6) & 1;
                val = ring != 0 ? 224 : 44;
            } else if (x < w / 2 && y >= h / 2) {
                // Fine 4x4 checkerboard
                int chk = (((x + frame_idx) >> 2) ^ (y >> 2)) & 1;
                val = chk != 0 ? 216 : 48;
            } else {
                // Radial wedge spokes (approximated via integer cross products)
                int ax = dx < 0 ? -dx : dx;
                int ay = dy < 0 ? -dy : dy;
                int spoke = ((ax * 3 - ay * 5 + phase) >> 4) & 1;
                val = spoke != 0 ? 238 : 32;
            }

            // Crisp outer border box
            if (x == 6 || x == w - 7 || y == 6 || y == h - 7) {
                val = 248;
            }

            int p = (y * w + x) * 4;
            dst[p + 0] = (char)val;
            dst[p + 1] = (char)val;
            dst[p + 2] = (char)val;
            dst[p + 3] = 255;
        }
    }
}
