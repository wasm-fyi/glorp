#include "color.h"
#include "glorp_shim.h"

static inline uint8_t quant_u8(float x) {
    if (x <= 0.0f) return 0;
    if (x >= 1.0f) return 255;
    return (uint8_t)(x * 255.0f + 0.5f);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    Lut3D *lut = (Lut3D *)glorp_malloc(sizeof(Lut3D));
    if (!lut) return 1;
    lut3d_build_oklab(lut, 1.18f, 0.14f, 1.08f);

    const uint32_t W = 80, H = 80;
    uint8_t *out_buf = (uint8_t *)glorp_malloc(W * H * 4);
    if (!out_buf) return 2;

    uint64_t hash = glorp_fnv1a64_init();

    for (uint32_t y = 0; y < H; y++) {
        for (uint32_t x = 0; x < W; x++) {
            ColorRgb srgb = {
                (float)((x * 3 + y) & 0xFF) / 255.0f,
                (float)((y * 3 + (x >> 1)) & 0xFF) / 255.0f,
                (float)(((x ^ y) * 5) & 0xFF) / 255.0f
            };

            // Pipeline 1: sRGB -> Linear -> CIEXYZ -> CIELAB -> CIEXYZ -> Linear
            ColorRgb lin = srgb_to_linear(srgb);
            ColorXyz xyz = linear_to_xyz(lin);
            ColorLab lab = xyz_to_lab(xyz);
            ColorXyz xyz_rt = lab_to_xyz(lab);
            ColorRgb lin_rt = xyz_to_linear(xyz_rt);

            // Pipeline 2: Linear -> Oklab -> chroma boost & clamp -> Linear -> sRGB -> HSV -> sRGB
            ColorOklab ok = linear_to_oklab(lin_rt);
            ok.a *= 1.12f;
            ok.b *= 1.12f;
            ColorRgb lin_clamped = oklab_to_linear_clamped(ok);
            ColorRgb srgb_clamped = linear_to_srgb(lin_clamped);
            ColorHsv hsv = srgb_to_hsv(srgb_clamped);
            hsv.h += 0.03f;
            ColorRgb srgb_hsv = hsv_to_srgb(hsv);

            // Pipeline 3: Trilinear 17^3 Oklab 3D LUT grading
            ColorRgb graded = lut3d_sample_trilinear(lut, srgb_hsv);

            size_t off = (y * W + x) * 4;
            out_buf[off + 0] = quant_u8(graded.r);
            out_buf[off + 1] = quant_u8(graded.g);
            out_buf[off + 2] = quant_u8(graded.b);
            out_buf[off + 3] = quant_u8(lab.L * 0.01f);
        }
    }

    hash = glorp_fnv1a64_bytes(hash, out_buf, W * H * 4);
    return hash;
}
