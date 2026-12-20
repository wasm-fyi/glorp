module fb;

const uint FB_W = 192;
const uint FB_H = 192;
const uint FB_PIXELS = FB_W * FB_H;

struct Framebuffer {
    uint[FB_PIXELS] rgba;      // Packed RGBA8: R | (G << 8) | (B << 16) | (A << 24)
    uint[256] srgb_to_lin_q16; // Linear [0..65536]
    char[4097] lin_to_srgb;    // Maps 12-bit linear [0..4096] -> sRGB [0..255]
    bool lut_ready;
}

fn double fsqrt_nr(double x) @inline {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 8; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn void Framebuffer.init_luts(&self) {
    if (self.lut_ready) return;
    // Approximate gamma 2.25 cleanly via x^(9/4) = x^2 * x^(1/4) and inverse x^(4/9)
    //Wait: gamma 2.2 is closely modeled by sRGB transfer x^2 * sqrt(sqrt(x)) (gamma=2.25)
    // using pure IEEE-754 arithmetic + Newton-Raphson sqrt for 100% bit-exact determinism.
    for (uint i = 0; i < 256; i++) {
        double u = (double)i / 255.0;
        double lin = u <= 0.04045 ? (u / 12.92) : (u * u * fsqrt_nr(fsqrt_nr(u)));
        uint q = (uint)(lin * 65536.0 + 0.5);
        if (q > 65536) q = 65536;
        self.srgb_to_lin_q16[i] = q;
    }

    // Build inverse LUT using monotonic binary search over sRGB curve
    for (uint i = 0; i <= 4096; i++) {
        double target = (double)i / 4096.0;
        double lo = 0.0;
        double hi = 1.0;
        for (int it = 0; it < 16; it++) {
            double mid = 0.5 * (lo + hi);
            double lin = mid <= 0.04045 ? (mid / 12.92) : (mid * mid * fsqrt_nr(fsqrt_nr(mid)));
            if (lin < target) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        int s = (int)(0.5 * (lo + hi) * 255.0 + 0.5);
        if (s < 0) s = 0;
        if (s > 255) s = 255;
        self.lin_to_srgb[i] = (char)s;
    }
    self.lut_ready = true;
}

fn void Framebuffer.clear(&self, uint rgba) {
    for (uint i = 0; i < FB_PIXELS; i++) {
        self.rgba[i] = rgba;
    }
}

fn void Framebuffer.plot_solid(&self, int x, int y, uint rgba) @inline {
    if (x < 0 || y < 0 || x >= (int)FB_W || y >= (int)FB_H) return;
    self.rgba[(uint)y * FB_W + (uint)x] = rgba;
}

// Blend pixel with Q16 fractional coverage [0..65536] in linear light space
fn void Framebuffer.blend_aa_q16(&self, int x, int y, uint color_rgba, uint cov_q16) {
    if (x < 0 || y < 0 || x >= (int)FB_W || y >= (int)FB_H) return;
    if (cov_q16 == 0) return;
    if (cov_q16 > 65536) cov_q16 = 65536;

    uint idx = (uint)y * FB_W + (uint)x;
    uint dst = self.rgba[idx];

    uint sr = color_rgba & 0xFF;
    uint sg = (color_rgba >> 8) & 0xFF;
    uint sb = (color_rgba >> 16) & 0xFF;
    uint sa = (color_rgba >> 24) & 0xFF;

    uint eff_a_q16 = (cov_q16 * sa + 127) / 255;
    if (eff_a_q16 == 0) return;
    uint inv_a_q16 = 65536 - eff_a_q16;

    uint dr = dst & 0xFF;
    uint dg = (dst >> 8) & 0xFF;
    uint db = (dst >> 16) & 0xFF;
    uint da = (dst >> 24) & 0xFF;

    uint lr = (self.srgb_to_lin_q16[sr] * eff_a_q16 + self.srgb_to_lin_q16[dr] * inv_a_q16) >> 16;
    uint lg = (self.srgb_to_lin_q16[sg] * eff_a_q16 + self.srgb_to_lin_q16[dg] * inv_a_q16) >> 16;
    uint lb = (self.srgb_to_lin_q16[sb] * eff_a_q16 + self.srgb_to_lin_q16[db] * inv_a_q16) >> 16;

    uint out_r = self.lin_to_srgb[(lr + 8) >> 4];
    uint out_g = self.lin_to_srgb[(lg + 8) >> 4];
    uint out_b = self.lin_to_srgb[(lb + 8) >> 4];
    uint out_a = ((eff_a_q16 * 255 + inv_a_q16 * da) >> 16);
    if (out_a > 255) out_a = 255;

    self.rgba[idx] = out_r | (out_g << 8) | (out_b << 16) | (out_a << 24);
}
