module glorp::tonemap;

alias Float4 = float[<4>];
alias Int4 = int[<4>];
alias Uint4 = uint[<4>];

const uint IMG_W = 96;
const uint IMG_H = 64;
const uint PIXELS = IMG_W * IMG_H;
const uint VECS = PIXELS / 4;

fn float fast_exp2(float x) @inline {
    if (x < -126.0f) return 0.0f;
    if (x > 127.0f) return 3.4e38f;
    float xf = (float)(int)(x >= 0.0f ? x : x - 1.0f);
    float f = x - xf;
    float p = 1.0f + f * (0.69314718f + f * (0.24022651f + f * (0.05550411f + f * 0.00961813f)));
    int exp_i = (int)xf + 127;
    uint bits = (uint)exp_i << 23;
    float scale = *(float*)&bits;
    return p * scale;
}

fn float fast_exp(float x) @inline {
    return fast_exp2(x * 1.4426950408889634f);
}

fn float fast_log2(float x) @inline {
    if (x <= 1e-30f) return -100.0f;
    uint bits = *(uint*)&x;
    int exp_i = (int)((bits >> 23) & 0xFFu) - 127;
    uint mant_bits = (bits & 0x007FFFFFu) | 0x3F800000u;
    float m = *(float*)&mant_bits;
    float u = (m - 1.0f) / (m + 1.0f);
    float u2 = u * u;
    float l2m = 2.8853900817779268f * u * (1.0f + u2 * (0.33333333f + u2 * 0.2f));
    return (float)exp_i + l2m;
}

fn float fast_log(float x) @inline {
    return fast_log2(x) * 0.6931471805599453f;
}

fn Float4 fast_pow_srgb_v4(Float4 c) @inline {
    // sRGB gamma ~ c^(1/2.4) approximated on [0.0031308, 1.0] using sqrt + rational fit
    Float4 s1 = $$sqrt(c);
    Float4 s2 = $$sqrt(s1);
    Float4 s3 = $$sqrt(s2);
    // 1/2.4 = 0.416667 = 0.5 - 0.125 + 0.041667
    // Fast accurate piecewise blend: c^0.416667 ~ 0.55*s1 + 0.55*s2 - 0.10*s3 (refined by Newton/Chebyshev)
    // Actually exact polynomial in s1 = sqrt(c) on [0.055, 1.0]:
    // c^(5/12) = s1^(5/6). On [0.055, 1.0], s1^(5/6) = s1 / s1^(1/6)
    return 1.055f * (0.045f * s3 + 0.485f * s2 + 0.470f * s1) - 0.055f;
}

fn Float4 min_v4(Float4 a, Float4 b) @inline {
    return $$select($$veccomplt(a, b), a, b);
}

fn Float4 max_v4(Float4 a, Float4 b) @inline {
    return $$select($$veccompgt(a, b), a, b);
}

fn Float4 abs_v4(Float4 a) @inline {
    Float4 z = { 0.0f, 0.0f, 0.0f, 0.0f };
    return $$select($$veccomplt(a, z), -a, a);
}

fn Float4 clamp01_v4(Float4 v) @inline {
    Float4 zero = { 0.0f, 0.0f, 0.0f, 0.0f };
    Float4 one = { 1.0f, 1.0f, 1.0f, 1.0f };
    return min_v4(max_v4(v, zero), one);
}

fn Float4 srgb_oetf_v4(Float4 c) @inline {
    Float4 x = clamp01_v4(c);
    Float4 lin = x * 12.92f;
    Float4 gam = fast_pow_srgb_v4(x);
    Float4 thresh = { 0.0031308f, 0.0031308f, 0.0031308f, 0.0031308f };
    return clamp01_v4($$select($$veccomple(x, thresh), lin, gam));
}

fn Float4 luminance_v4(Float4 r, Float4 g, Float4 b) @inline {
    return r * 0.2126f + g * 0.7152f + b * 0.0722f;
}

// ACES RRT/ODT fitted rational curve vectorized over 4 pixels at once
fn Float4 aces_curve_v4(Float4 v) @inline {
    Float4 num = v * (v + 0.0245786f) - 0.000090537f;
    Float4 den = v * (0.983729f * v + 0.4329510f) + 0.238081f;
    return num / den;
}

fn void tonemap_aces_4px(Float4 r, Float4 g, Float4 b, float exposure, Float4* out_r, Float4* out_g, Float4* out_b) @inline {
    Float4 er = r * exposure;
    Float4 eg = g * exposure;
    Float4 eb = b * exposure;

    // sRGB -> AP1 (ACESInputMat)
    Float4 ar = er * 0.59719f + eg * 0.35458f + eb * 0.04823f;
    Float4 ag = er * 0.07600f + eg * 0.90834f + eb * 0.01566f;
    Float4 ab = er * 0.02840f + eg * 0.13383f + eb * 0.83777f;

    // Fitted RRT + ODT
    ar = aces_curve_v4(ar);
    ag = aces_curve_v4(ag);
    ab = aces_curve_v4(ab);

    // AP1 -> sRGB (ACESOutputMat)
    *out_r = clamp01_v4(ar * 1.60475f - ag * 0.53108f - ab * 0.07367f);
    *out_g = clamp01_v4(-ar * 0.10208f + ag * 1.10813f - ab * 0.00605f);
    *out_b = clamp01_v4(-ar * 0.00327f - ag * 0.07276f + ab * 1.07602f);
}

fn Float4 uncharted2_curve_v4(Float4 x) @inline {
    return ((x * (0.15f * x + 0.05f) + 0.004f) / (x * (0.15f * x + 0.50f) + 0.06f)) - 0.06666667f;
}

fn void tonemap_uncharted2_4px(Float4 r, Float4 g, Float4 b, float exposure, Float4* out_r, Float4* out_g, Float4* out_b) @inline {
    float eb = exposure * 2.0f;
    Float4 w = { 11.2f, 11.2f, 11.2f, 11.2f };
    Float4 white_scale = 1.0f / uncharted2_curve_v4(w);
    *out_r = clamp01_v4(uncharted2_curve_v4(r * eb) * white_scale);
    *out_g = clamp01_v4(uncharted2_curve_v4(g * eb) * white_scale);
    *out_b = clamp01_v4(uncharted2_curve_v4(b * eb) * white_scale);
}

fn void tonemap_reinhard_4px(Float4 r, Float4 g, Float4 b, Float4 local_lum, float key_scale, float inv_lwhite2, Float4* out_r, Float4* out_g, Float4* out_b) @inline {
    Float4 lum = luminance_v4(r, g, b);
    Float4 eps = { 1e-6f, 1e-6f, 1e-6f, 1e-6f };
    Float4 safe_lum = max_v4(lum, eps);
    Float4 l_scaled = lum * key_scale;
    Float4 l_surround = local_lum * key_scale;
    Float4 l_tone = (l_scaled * (1.0f + l_scaled * inv_lwhite2)) / (1.0f + l_surround);
    Float4 factor = l_tone / safe_lum;
    *out_r = clamp01_v4(r * factor);
    *out_g = clamp01_v4(g * factor);
    *out_b = clamp01_v4(b * factor);
}

fn ulong pack_rgb8_4px(Float4 r, Float4 g, Float4 b) @inline {
    Float4 sr = srgb_oetf_v4(r) * 255.0f + 0.5f;
    Float4 sg = srgb_oetf_v4(g) * 255.0f + 0.5f;
    Float4 sb = srgb_oetf_v4(b) * 255.0f + 0.5f;
    Int4 ir = (Int4)sr;
    Int4 ig = (Int4)sg;
    Int4 ib = (Int4)sb;
    Int4 packed = (ir << 16) | (ig << 8) | ib;
    return ((ulong)(uint)packed[0] << 48) ^ ((ulong)(uint)packed[1] << 32) ^ ((ulong)(uint)packed[2] << 16) ^ (ulong)(uint)packed[3];
}
