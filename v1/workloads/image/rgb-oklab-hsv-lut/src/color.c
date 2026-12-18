#include "color.h"
#include <math.h>
#include <string.h>

static inline float clampf01(float x) {
    if (x < 0.0f) return 0.0f;
    if (x > 1.0f) return 1.0f;
    return x;
}

static inline float max3f(float a, float b, float c) {
    float m = a > b ? a : b;
    return m > c ? m : c;
}

static inline float min3f(float a, float b, float c) {
    float m = a < b ? a : b;
    return m < c ? m : c;
}

/* Deterministic IEEE-754 float32 cube root via fast seed + 3 Newton-Raphson iterations */
static inline float cbrtf_det(float x) {
    if (x == 0.0f) return 0.0f;
    float ax = fabsf(x);
    uint32_t bits;
    memcpy(&bits, &ax, sizeof(bits));
    bits = bits / 3u + 0x2a514067u;
    float y;
    memcpy(&y, &bits, sizeof(y));
    y = (2.0f * y + ax / (y * y)) * (1.0f / 3.0f);
    y = (2.0f * y + ax / (y * y)) * (1.0f / 3.0f);
    y = (2.0f * y + ax / (y * y)) * (1.0f / 3.0f);
    return x < 0.0f ? -y : y;
}

float srgb_comp_to_linear(float c) {
    c = clampf01(c);
    if (c <= 0.04045f) return c / 12.92f;
    return powf((c + 0.055f) / 1.055f, 2.4f);
}

float linear_comp_to_srgb(float c) {
    c = clampf01(c);
    if (c <= 0.0031308f) return 12.92f * c;
    return 1.055f * powf(c, 1.0f / 2.4f) - 0.055f;
}

ColorRgb srgb_to_linear(ColorRgb c) {
    return (ColorRgb){
        srgb_comp_to_linear(c.r),
        srgb_comp_to_linear(c.g),
        srgb_comp_to_linear(c.b)
    };
}

ColorRgb linear_to_srgb(ColorRgb c) {
    return (ColorRgb){
        linear_comp_to_srgb(c.r),
        linear_comp_to_srgb(c.g),
        linear_comp_to_srgb(c.b)
    };
}

ColorXyz linear_to_xyz(ColorRgb c) {
    return (ColorXyz){
        0.4124564f * c.r + 0.3575761f * c.g + 0.1804375f * c.b,
        0.2126729f * c.r + 0.7151522f * c.g + 0.0721750f * c.b,
        0.0193339f * c.r + 0.1191920f * c.g + 0.9503041f * c.b
    };
}

ColorRgb xyz_to_linear(ColorXyz xyz) {
    return (ColorRgb){
         3.2404542f * xyz.x - 1.5371385f * xyz.y - 0.4985314f * xyz.z,
        -0.9692660f * xyz.x + 1.8760108f * xyz.y + 0.0415560f * xyz.z,
         0.0556434f * xyz.x - 0.2040259f * xyz.y + 1.0572252f * xyz.z
    };
}

static inline float lab_f(float t) {
    const float eps = 216.0f / 24389.0f;
    const float kappa = 24389.0f / 27.0f;
    if (t > eps) return cbrtf_det(t);
    return (kappa * t + 16.0f) / 116.0f;
}

static inline float lab_f_inv(float f) {
    const float eps = 216.0f / 24389.0f;
    const float kappa = 24389.0f / 27.0f;
    float f3 = f * f * f;
    if (f3 > eps) return f3;
    return (116.0f * f - 16.0f) / kappa;
}

ColorLab xyz_to_lab(ColorXyz xyz) {
    const float Xn = 0.95047f, Yn = 1.00000f, Zn = 1.08883f;
    float fx = lab_f(xyz.x / Xn);
    float fy = lab_f(xyz.y / Yn);
    float fz = lab_f(xyz.z / Zn);
    return (ColorLab){
        116.0f * fy - 16.0f,
        500.0f * (fx - fy),
        200.0f * (fy - fz)
    };
}

ColorXyz lab_to_xyz(ColorLab lab) {
    const float Xn = 0.95047f, Yn = 1.00000f, Zn = 1.08883f;
    float fy = (lab.L + 16.0f) / 116.0f;
    float fx = lab.a / 500.0f + fy;
    float fz = fy - lab.b / 200.0f;
    return (ColorXyz){
        Xn * lab_f_inv(fx),
        Yn * lab_f_inv(fy),
        Zn * lab_f_inv(fz)
    };
}

ColorOklab linear_to_oklab(ColorRgb c) {
    float l = 0.4122214708f * c.r + 0.5363325363f * c.g + 0.0514459929f * c.b;
    float m = 0.2119034982f * c.r + 0.6806995451f * c.g + 0.1073969566f * c.b;
    float s = 0.0883024619f * c.r + 0.2817188376f * c.g + 0.6299787005f * c.b;

    float l_ = cbrtf_det(l);
    float m_ = cbrtf_det(m);
    float s_ = cbrtf_det(s);

    return (ColorOklab){
        0.2104542553f * l_ + 0.7936177850f * m_ - 0.0040720468f * s_,
        1.9779984951f * l_ - 2.4285922050f * m_ + 0.4505937099f * s_,
        0.0259040371f * l_ + 0.7827717662f * m_ - 0.8086757660f * s_
    };
}

ColorRgb oklab_to_linear(ColorOklab c) {
    float l_ = c.L + 0.3963377774f * c.a + 0.2158037573f * c.b;
    float m_ = c.L - 0.1055613458f * c.a - 0.0638541728f * c.b;
    float s_ = c.L - 0.0894841775f * c.a - 1.2914855480f * c.b;

    float l = l_ * l_ * l_;
    float m = m_ * m_ * m_;
    float s = s_ * s_ * s_;

    return (ColorRgb){
        +4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s,
        -1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s,
        -0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s
    };
}

static inline int in_srgb_gamut(ColorRgb c) {
    return c.r >= 0.0f && c.r <= 1.0f &&
           c.g >= 0.0f && c.g <= 1.0f &&
           c.b >= 0.0f && c.b <= 1.0f;
}

/* Gamut-preserving Oklch chroma bisection clamp to stay strictly inside linear [0,1]^3 */
ColorRgb oklab_to_linear_clamped(ColorOklab c) {
    if (c.L <= 0.0f) return (ColorRgb){0.0f, 0.0f, 0.0f};
    if (c.L >= 1.0f) return (ColorRgb){1.0f, 1.0f, 1.0f};
    ColorRgb raw = oklab_to_linear(c);
    if (in_srgb_gamut(raw)) return raw;

    float lo = 0.0f, hi = 1.0f;
    for (int it = 0; it < 12; it++) {
        float mid = 0.5f * (lo + hi);
        ColorOklab test = {c.L, c.a * mid, c.b * mid};
        if (in_srgb_gamut(oklab_to_linear(test))) lo = mid;
        else hi = mid;
    }
    ColorRgb clamped = oklab_to_linear((ColorOklab){c.L, c.a * lo, c.b * lo});
    return (ColorRgb){clampf01(clamped.r), clampf01(clamped.g), clampf01(clamped.b)};
}

ColorHsv srgb_to_hsv(ColorRgb c) {
    float mx = max3f(c.r, c.g, c.b);
    float mn = min3f(c.r, c.g, c.b);
    float d = mx - mn;
    float h = 0.0f;
    if (d > 1e-6f) {
        if (mx == c.r) {
            h = fmodf((c.g - c.b) / d + 6.0f, 6.0f);
        } else if (mx == c.g) {
            h = (c.b - c.r) / d + 2.0f;
        } else {
            h = (c.r - c.g) / d + 4.0f;
        }
        h /= 6.0f;
    }
    float s = mx > 1e-6f ? (d / mx) : 0.0f;
    return (ColorHsv){h, s, mx};
}

ColorRgb hsv_to_srgb(ColorHsv hsv) {
    float h = fmodf(hsv.h, 1.0f);
    if (h < 0.0f) h += 1.0f;
    float h6 = h * 6.0f;
    int i = (int)floorf(h6);
    float f = h6 - (float)i;
    float p = hsv.v * (1.0f - hsv.s);
    float q = hsv.v * (1.0f - f * hsv.s);
    float t = hsv.v * (1.0f - (1.0f - f) * hsv.s);
    switch (i % 6) {
        case 0: return (ColorRgb){hsv.v, t, p};
        case 1: return (ColorRgb){q, hsv.v, p};
        case 2: return (ColorRgb){p, hsv.v, t};
        case 3: return (ColorRgb){p, q, hsv.v};
        case 4: return (ColorRgb){t, p, hsv.v};
        default: return (ColorRgb){hsv.v, p, q};
    }
}

void lut3d_build_oklab(Lut3D *lut, float chroma_boost, float hue_shift_rad, float contrast) {
    float cs = cosf(hue_shift_rad);
    float sn = sinf(hue_shift_rad);
    float inv_max = 1.0f / (float)(LUT_SIZE - 1);

    for (int bi = 0; bi < LUT_SIZE; bi++) {
        for (int gi = 0; gi < LUT_SIZE; gi++) {
            for (int ri = 0; ri < LUT_SIZE; ri++) {
                ColorRgb srgb = {ri * inv_max, gi * inv_max, bi * inv_max};
                ColorRgb lin = srgb_to_linear(srgb);
                ColorOklab ok = linear_to_oklab(lin);

                // Apply perceptual contrast curve on Oklab L + chroma boost + hue rotation
                float L_centered = ok.L - 0.5f;
                ok.L = clampf01(0.5f + L_centered * contrast);
                float a2 = (ok.a * cs - ok.b * sn) * chroma_boost;
                float b2 = (ok.a * sn + ok.b * cs) * chroma_boost;
                ok.a = a2;
                ok.b = b2;

                ColorRgb lin_out = oklab_to_linear_clamped(ok);
                ColorRgb srgb_out = linear_to_srgb(lin_out);
                lut->table[(bi * LUT_SIZE + gi) * LUT_SIZE + ri] = srgb_out;
            }
        }
    }
}

static inline ColorRgb lerp_rgb(ColorRgb a, ColorRgb b, float t) {
    return (ColorRgb){
        a.r + (b.r - a.r) * t,
        a.g + (b.g - a.g) * t,
        a.b + (b.b - a.b) * t
    };
}

ColorRgb lut3d_sample_trilinear(const Lut3D *lut, ColorRgb srgb) {
    float scale = (float)(LUT_SIZE - 1);
    float rf = clampf01(srgb.r) * scale;
    float gf = clampf01(srgb.g) * scale;
    float bf = clampf01(srgb.b) * scale;

    int r0 = (int)floorf(rf), g0 = (int)floorf(gf), b0 = (int)floorf(bf);
    int r1 = r0 + 1 < LUT_SIZE ? r0 + 1 : r0;
    int g1 = g0 + 1 < LUT_SIZE ? g0 + 1 : g0;
    int b1 = b0 + 1 < LUT_SIZE ? b0 + 1 : b0;

    float tr = rf - (float)r0;
    float tg = gf - (float)g0;
    float tb = bf - (float)b0;

    #define LUT_AT(rr, gg, bb) (lut->table[((bb) * LUT_SIZE + (gg)) * LUT_SIZE + (rr)])
    ColorRgb c00 = lerp_rgb(LUT_AT(r0, g0, b0), LUT_AT(r1, g0, b0), tr);
    ColorRgb c10 = lerp_rgb(LUT_AT(r0, g1, b0), LUT_AT(r1, g1, b0), tr);
    ColorRgb c01 = lerp_rgb(LUT_AT(r0, g0, b1), LUT_AT(r1, g0, b1), tr);
    ColorRgb c11 = lerp_rgb(LUT_AT(r0, g1, b1), LUT_AT(r1, g1, b1), tr);
    #undef LUT_AT

    ColorRgb c0 = lerp_rgb(c00, c10, tg);
    ColorRgb c1 = lerp_rgb(c01, c11, tg);
    return lerp_rgb(c0, c1, tb);
}
