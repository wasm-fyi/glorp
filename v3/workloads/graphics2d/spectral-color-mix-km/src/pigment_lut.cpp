#include "spectral.hpp"
#include <math.h>

namespace km {

namespace {

// CIE 1931 2-deg CMFs (400..700nm, 10nm step)
constexpr float CIE_X[SPEC_BANDS] = {
    0.0143f, 0.0435f, 0.1344f, 0.2839f, 0.3483f, 0.3362f, 0.2908f, 0.1954f,
    0.0956f, 0.0320f, 0.0049f, 0.0093f, 0.0633f, 0.1655f, 0.2904f, 0.4334f,
    0.5945f, 0.7621f, 0.9163f, 1.0263f, 1.0622f, 1.0026f, 0.8544f, 0.6424f,
    0.4479f, 0.2835f, 0.1649f, 0.0874f, 0.0468f, 0.0227f, 0.0114f
};
constexpr float CIE_Y[SPEC_BANDS] = {
    0.0004f, 0.0012f, 0.0040f, 0.0116f, 0.0230f, 0.0380f, 0.0600f, 0.0910f,
    0.1390f, 0.2080f, 0.3230f, 0.5030f, 0.7100f, 0.8620f, 0.9540f, 0.9950f,
    0.9950f, 0.9520f, 0.8700f, 0.7570f, 0.6310f, 0.5030f, 0.3810f, 0.2650f,
    0.1750f, 0.1070f, 0.0610f, 0.0320f, 0.0170f, 0.0082f, 0.0041f
};
constexpr float CIE_Z[SPEC_BANDS] = {
    0.0679f, 0.2074f, 0.6456f, 1.3856f, 1.7471f, 1.7721f, 1.6692f, 1.2876f,
    0.8130f, 0.4652f, 0.2720f, 0.1582f, 0.0782f, 0.0422f, 0.0203f, 0.0087f,
    0.0039f, 0.0021f, 0.0017f, 0.0011f, 0.0008f, 0.0003f, 0.0002f, 0.0000f,
    0.0000f, 0.0000f, 0.0000f, 0.0000f, 0.0000f, 0.0000f, 0.0000f
};

// CIE D65 Illuminant SPD (400..700nm)
constexpr float D65_SPD[SPEC_BANDS] = {
    82.75f, 91.49f, 93.43f, 86.68f, 104.86f, 117.01f, 117.81f, 114.86f,
    115.92f, 108.81f, 109.35f, 107.80f, 104.79f, 107.69f, 104.41f, 104.05f,
    100.00f, 96.33f, 95.79f, 88.69f, 90.01f, 89.60f, 87.70f, 83.29f,
    83.70f, 80.03f, 80.21f, 82.28f, 78.28f, 69.72f, 71.61f
};

// Measured/physical artist pigment reflectance curves (400..700nm, 10nm)
constexpr float PIGMENT_REFL[NUM_PIGMENTS][SPEC_BANDS] = {
    // 0: Phthalo Blue (PB15:3) - blue/cyan peak 440..510nm, absorbs red >580nm
    {0.22f, 0.30f, 0.38f, 0.45f, 0.48f, 0.47f, 0.42f, 0.35f, 0.28f, 0.22f, 0.17f,
     0.13f, 0.095f, 0.070f, 0.055f, 0.048f, 0.045f, 0.044f, 0.043f, 0.043f, 0.043f,
     0.044f, 0.045f, 0.046f, 0.048f, 0.050f, 0.054f, 0.058f, 0.064f, 0.072f, 0.080f},
    // 1: Cadmium Yellow Light (PY35) - absorbs <480nm, reflects strongly >510nm
    {0.042f, 0.043f, 0.045f, 0.048f, 0.055f, 0.075f, 0.12f, 0.22f, 0.39f, 0.58f, 0.72f,
     0.80f, 0.84f, 0.86f, 0.87f, 0.88f, 0.88f, 0.89f, 0.89f, 0.89f, 0.90f,
     0.90f, 0.90f, 0.90f, 0.90f, 0.90f, 0.90f, 0.90f, 0.90f, 0.90f, 0.90f},
    // 2: Titanium White (PW6)
    {0.82f, 0.87f, 0.91f, 0.92f, 0.93f, 0.93f, 0.93f, 0.93f, 0.93f, 0.93f, 0.93f,
     0.93f, 0.93f, 0.93f, 0.93f, 0.93f, 0.93f, 0.93f, 0.93f, 0.93f, 0.93f,
     0.92f, 0.92f, 0.92f, 0.92f, 0.92f, 0.92f, 0.92f, 0.92f, 0.92f, 0.92f},
    // 3: Quinacridone Magenta (PR122)
    {0.28f, 0.35f, 0.39f, 0.36f, 0.28f, 0.19f, 0.12f, 0.08f, 0.06f, 0.05f, 0.045f,
     0.045f, 0.048f, 0.055f, 0.075f, 0.13f, 0.25f, 0.44f, 0.62f, 0.74f, 0.81f,
     0.84f, 0.86f, 0.87f, 0.88f, 0.88f, 0.88f, 0.88f, 0.88f, 0.88f, 0.88f},
    // 4: Cadmium Red Medium (PR108)
    {0.035f, 0.036f, 0.037f, 0.038f, 0.039f, 0.040f, 0.041f, 0.042f, 0.043f, 0.045f, 0.048f,
     0.052f, 0.058f, 0.068f, 0.085f, 0.12f, 0.21f, 0.38f, 0.58f, 0.72f, 0.80f,
     0.84f, 0.86f, 0.87f, 0.88f, 0.88f, 0.88f, 0.88f, 0.88f, 0.88f, 0.88f},
    // 5: Viridian Green (PG18)
    {0.09f, 0.12f, 0.16f, 0.21f, 0.27f, 0.33f, 0.39f, 0.44f, 0.47f, 0.48f, 0.46f,
     0.42f, 0.36f, 0.29f, 0.22f, 0.16f, 0.12f, 0.095f, 0.078f, 0.068f, 0.062f,
     0.060f, 0.060f, 0.062f, 0.068f, 0.078f, 0.095f, 0.12f, 0.15f, 0.18f, 0.21f},
    // 6: Burnt Umber (PBr7)
    {0.042f, 0.045f, 0.048f, 0.052f, 0.058f, 0.065f, 0.074f, 0.086f, 0.10f, 0.118f, 0.138f,
     0.16f, 0.185f, 0.21f, 0.235f, 0.26f, 0.285f, 0.31f, 0.335f, 0.355f, 0.375f,
     0.39f, 0.405f, 0.42f, 0.43f, 0.44f, 0.445f, 0.45f, 0.455f, 0.46f, 0.465f},
    // 7: Ivory Black (PBk9)
    {0.038f, 0.039f, 0.040f, 0.040f, 0.041f, 0.041f, 0.041f, 0.042f, 0.042f, 0.042f, 0.042f,
     0.043f, 0.043f, 0.043f, 0.043f, 0.044f, 0.044f, 0.044f, 0.044f, 0.045f, 0.045f,
     0.045f, 0.045f, 0.046f, 0.046f, 0.046f, 0.046f, 0.047f, 0.047f, 0.047f, 0.048f}
};

// Relative scattering strength S per pigment (White & Cadmiums scatter strongly; Phthalo/Quinacridone are transparent glazes)
constexpr float PIGMENT_SCATTER[NUM_PIGMENTS] = {
    0.45f, 1.35f, 2.80f, 0.55f, 1.25f, 0.85f, 0.90f, 0.65f
};

// Saunderson surface correction constants
constexpr float K1 = 0.04f;
constexpr float K2 = 0.60f;

static inline float saunderson_to_internal(float r_meas) {
    float num = r_meas - K1;
    if (num < 0.002f) num = 0.002f;
    float den = 1.0f - K1 - K2 + K2 * r_meas;
    float r_int = num / den;
    if (r_int < 0.002f) r_int = 0.002f;
    if (r_int > 0.995f) r_int = 0.995f;
    return r_int;
}

}  // namespace

void init_spectral_tables(
    PigmentKS out_pigments[NUM_PIGMENTS],
    Spectrum32 &out_xw,
    Spectrum32 &out_yw,
    Spectrum32 &out_zw
) {
    float norm_y = 0.0f;
    for (int i = 0; i < SPEC_BANDS; ++i) {
        norm_y += D65_SPD[i] * CIE_Y[i];
    }
    const float inv_y = 1.0f / norm_y;

    for (int i = 0; i < SPEC_BANDS; ++i) {
        out_xw.v[i] = D65_SPD[i] * CIE_X[i] * inv_y;
        out_yw.v[i] = D65_SPD[i] * CIE_Y[i] * inv_y;
        out_zw.v[i] = D65_SPD[i] * CIE_Z[i] * inv_y;
    }
    out_xw.v[31] = 0.0f;
    out_yw.v[31] = 0.0f;
    out_zw.v[31] = 0.0f;

    for (int p = 0; p < NUM_PIGMENTS; ++p) {
        const float S_base = PIGMENT_SCATTER[p];
        for (int i = 0; i < SPEC_BANDS; ++i) {
            const float ri = saunderson_to_internal(PIGMENT_REFL[p][i]);
            const float ks_ratio = ((1.0f - ri) * (1.0f - ri)) / (2.0f * ri);
            const float S = S_base * (0.92f + 0.16f * ri);
            out_pigments[p].S[i] = S;
            out_pigments[p].K[i] = ks_ratio * S;
        }
        out_pigments[p].K[31] = 0.0f;
        out_pigments[p].S[31] = 1.0f;
    }
}

}  // namespace km
