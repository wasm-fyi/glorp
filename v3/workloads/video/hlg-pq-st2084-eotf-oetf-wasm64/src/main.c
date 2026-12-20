#include "hdr_transfer.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

#define NUM_PIXELS 8192u
#define NUM_CHANS  (NUM_PIXELS * 4u)

static void synthesize_hdr_frame(float *linear_nits, float *linear_scene) {
    for (size_t i = 0; i < NUM_PIXELS; i++) {
        float t = (float)i / (float)(NUM_PIXELS - 1u);
        /* Logarithmic HDR exposure sweep from 0.005 nits up to 8000 nits */
        float base = 0.005f * expf(t * 14.28f);
        float pulse = 0.5f + 0.5f * sinf((float)i * 0.071f);
        float r = base * (0.4f + 0.9f * pulse);
        float g = base * (0.5f + 0.6f * (1.0f - pulse));
        float b = base * (0.3f + 0.8f * sinf((float)i * 0.037f + 1.1f) * sinf((float)i * 0.037f + 1.1f));
        float a = (t < 0.01f) ? 0.0f : base * 0.25f;

        if (r > 10000.0f) r = 10000.0f;
        if (g > 10000.0f) g = 10000.0f;
        if (b > 10000.0f) b = 10000.0f;
        if (a > 10000.0f) a = 10000.0f;

        linear_nits[i * 4u + 0u] = r;
        linear_nits[i * 4u + 1u] = g;
        linear_nits[i * 4u + 2u] = b;
        linear_nits[i * 4u + 3u] = a;

        /* Normalized scene-referred [0, 1] for HLG OETF */
        linear_scene[i * 4u + 0u] = r * (1.0f / 10000.0f);
        linear_scene[i * 4u + 1u] = g * (1.0f / 10000.0f);
        linear_scene[i * 4u + 2u] = b * (1.0f / 10000.0f);
        linear_scene[i * 4u + 3u] = a * (1.0f / 10000.0f);
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    float *lin_nits = (float *)glorp_malloc(NUM_CHANS * sizeof(float));
    float *lin_scene = (float *)glorp_malloc(NUM_CHANS * sizeof(float));
    float *rec_nits = (float *)glorp_malloc(NUM_CHANS * sizeof(float));
    float *disp_nits = (float *)glorp_malloc(NUM_CHANS * sizeof(float));
    int32_t *pq12 = (int32_t *)glorp_malloc(NUM_CHANS * sizeof(int32_t));
    int32_t *hlg10 = (int32_t *)glorp_malloc(NUM_CHANS * sizeof(int32_t));

    if (!lin_nits || !lin_scene || !rec_nits || !disp_nits || !pq12 || !hlg10) {
        return 0xDEAD0001ULL;
    }

    synthesize_hdr_frame(lin_nits, lin_scene);

    /* 1. PQ ST 2084 OETF -> 12-bit quantize -> PQ EOTF */
    hdr_pq_roundtrip_quantize(lin_nits, pq12, rec_nits, NUM_PIXELS);

    /* 2. HLG BT.2100 OETF -> 10-bit quantize -> HLG EOTF + OOTF (1000 nit display) */
    hdr_hlg_roundtrip_quantize(lin_scene, hlg10, disp_nits, NUM_PIXELS);

    /* 3. Cross-convert HLG display nits into PQ 12-bit code values */
    hdr_pq_roundtrip_quantize(disp_nits, pq12, rec_nits, NUM_PIXELS);

    /* Sanity check: 100-nit reference white must encode near ~0.508 PQ and roundtrip accurately */
    v128_t ref_pq = pq_oetf_nits_f32x4(wasm_f32x4_splat(100.0f));
    float pq100 = wasm_f32x4_extract_lane(ref_pq, 0);
    if (pq100 < 0.50f || pq100 > 0.52f) {
        return 0xDEAD0002ULL;
    }

    uint64_t h1 = XXH64(pq12, NUM_CHANS * sizeof(int32_t), 0x50513132ULL);
    uint64_t h2 = XXH64(hlg10, NUM_CHANS * sizeof(int32_t), 0x484C4731ULL);
    return glorp_fnv1a64_u64(h1, h2);
}
