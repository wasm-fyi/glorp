#pragma once

#include <stddef.h>
#include <stdint.h>

namespace km {

constexpr int SPEC_BANDS = 31;   // 400nm .. 700nm @ 10nm
constexpr int SPEC_PADDED = 32;  // 8 x f32x4 SIMD lanes
constexpr int NUM_PIGMENTS = 8;

enum PigmentId {
    PIG_PHTHALO_BLUE = 0,
    PIG_CADMIUM_YELLOW = 1,
    PIG_TITANIUM_WHITE = 2,
    PIG_QUIN_MAGENTA = 3,
    PIG_CADMIUM_RED = 4,
    PIG_VIRIDIAN_GREEN = 5,
    PIG_BURNT_UMBER = 6,
    PIG_IVORY_BLACK = 7
};

struct alignas(16) PigmentKS {
    float K[SPEC_PADDED];
    float S[SPEC_PADDED];
};

struct alignas(16) Spectrum32 {
    float v[SPEC_PADDED];
};

struct Rgb8 {
    uint8_t r;
    uint8_t g;
    uint8_t b;
    uint8_t a;
};

struct BrushStroke {
    float cx, cy;
    float radius;
    float opacity;
    float weights[NUM_PIGMENTS];
};

void init_spectral_tables(
    PigmentKS out_pigments[NUM_PIGMENTS],
    Spectrum32 &out_xw,
    Spectrum32 &out_yw,
    Spectrum32 &out_zw
);

// Mix N pigments by concentration weights using Kubelka-Munk K/S additivity + relaxed-SIMD
void mix_pigments_km(
    const PigmentKS pigments[NUM_PIGMENTS],
    const float weights[NUM_PIGMENTS],
    Spectrum32 &out_reflectance
);

// Glaze a translucent Kubelka-Munk film (thickness `d`) over an opaque substrate reflectance `R_sub`
void glaze_km_layer(
    const PigmentKS &film_ks,
    float thickness,
    const Spectrum32 &substrate_r,
    Spectrum32 &out_r
);

// Integrate 31-band reflectance against CIE D65 + 1931 CMFs -> sRGB8 using relaxed-SIMD
Rgb8 spectrum_to_srgb8(
    const Spectrum32 &refl,
    const Spectrum32 &xw,
    const Spectrum32 &yw,
    const Spectrum32 &zw
);

uint64_t render_spectral_canvas(
    const PigmentKS pigments[NUM_PIGMENTS],
    const Spectrum32 &xw,
    const Spectrum32 &yw,
    const Spectrum32 &zw
);

}  // namespace km
