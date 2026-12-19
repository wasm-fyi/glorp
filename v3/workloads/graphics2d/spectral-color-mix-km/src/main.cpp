#include "spectral.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace {

bool verify_km_kat(
    const km::PigmentKS pigments[km::NUM_PIGMENTS],
    const km::Spectrum32 &xw,
    const km::Spectrum32 &yw,
    const km::Spectrum32 &zw
) {
    // Physical Kubelka-Munk Blue + Yellow -> Green test!
    float mix_w[km::NUM_PIGMENTS] = {0.25f, 0.75f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};
    km::Spectrum32 green_refl;
    km::mix_pigments_km(pigments, mix_w, green_refl);
    const km::Rgb8 green = km::spectrum_to_srgb8(green_refl, xw, yw, zw);
    if (!(green.g > green.r && green.g > green.b)) {
        return false;
    }

    // Pure Titanium White -> high neutral luminance
    float white_w[km::NUM_PIGMENTS] = {0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};
    km::Spectrum32 white_refl;
    km::mix_pigments_km(pigments, white_w, white_refl);
    const km::Rgb8 white = km::spectrum_to_srgb8(white_refl, xw, yw, zw);
    return white.r > 220 && white.g > 220 && white.b > 220;
}

}  // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    km::PigmentKS pigments[km::NUM_PIGMENTS];
    km::Spectrum32 xw, yw, zw;
    km::init_spectral_tables(pigments, xw, yw, zw);

    if (!verify_km_kat(pigments, xw, yw, zw)) return 0ULL;

    // Run 256-step continuous spectral ramp blends across pigment pairs before canvas render
    uint64_t ramp_hash = 0x535045435452414CULL;
    km::Spectrum32 tmp_r;
    for (int step = 0; step <= 64; ++step) {
        const float t = static_cast<float>(step) / 64.0f;
        float w1[km::NUM_PIGMENTS] = {1.0f - t, t, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};
        km::mix_pigments_km(pigments, w1, tmp_r);
        const km::Rgb8 c1 = km::spectrum_to_srgb8(tmp_r, xw, yw, zw);
        ramp_hash = glorp_fnv1a64_u64(ramp_hash, (static_cast<uint64_t>(c1.r) << 16) | (static_cast<uint64_t>(c1.g) << 8) | c1.b);

        float w2[km::NUM_PIGMENTS] = {0.0f, 1.0f - t, 0.1f, t * 0.9f, 0.0f, 0.0f, 0.0f, 0.0f};
        km::mix_pigments_km(pigments, w2, tmp_r);
        const km::Rgb8 c2 = km::spectrum_to_srgb8(tmp_r, xw, yw, zw);
        ramp_hash = glorp_fnv1a64_u64(ramp_hash, (static_cast<uint64_t>(c2.r) << 16) | (static_cast<uint64_t>(c2.g) << 8) | c2.b);
    }

    const uint64_t canvas_hash = km::render_spectral_canvas(pigments, xw, yw, zw);
    if (canvas_hash == 0ULL) return 0ULL;
    return ramp_hash ^ canvas_hash;
}
