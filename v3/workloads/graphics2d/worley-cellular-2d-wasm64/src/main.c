#include "worley.h"

static inline uint64_t fnv1a_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)(v & 0xFFu);
    h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 8) & 0xFFu);
    h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 16) & 0xFFu);
    h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 24) & 0xFFu);
    h *= 1099511628211ULL;
    return h;
}

static inline uint32_t quant8(float x) {
    if (x < 0.0f) x = 0.0f;
    if (x > 1.0f) x = 1.0f;
    int v = (int)(x * 255.0f + 0.5f);
    if (v < 0) v = 0;
    if (v > 255) v = 255;
    return (uint32_t)v;
}

uint64_t benchmark(void) {
    const int W = 96;
    const int H = 96;
    uint64_t h = 14695981039346656037ULL;

    Worley4 oct1, oct2, manh, cheb;

    for (int py = 0; py < H; py++) {
        float y1 = (float)py * (6.0f / (float)H);
        float y2 = (float)py * (12.0f / (float)H);
        float y3 = (float)py * (8.0f / (float)H);

        for (int px = 0; px < W; px += 4) {
            float x1 = (float)px * (6.0f / (float)W);
            float x2 = (float)px * (12.0f / (float)W);
            float x3 = (float)px * (8.0f / (float)W);

            /* Tileable 6x6 Euclidean Worley octave 1 + 12x12 octave 2 */
            worley_eval_row4(y1, x1, 6.0f / (float)W, 0.92f, 6, 0x517CC1B7u, METRIC_EUCLIDEAN, &oct1);
            worley_eval_row4(y2, x2, 12.0f / (float)W, 0.85f, 12, 0x9E3779B9u, METRIC_EUCLIDEAN, &oct2);
            /* Manhattan & Chebyshev facet passes */
            worley_eval_row4(y3, x3, 8.0f / (float)W, 0.95f, 0, 0x243F6A88u, METRIC_MANHATTAN, &manh);
            worley_eval_row4(y3, x3, 8.0f / (float)W, 0.95f, 0, 0x85A308D3u, METRIC_CHEBYSHEV, &cheb);

            uint32_t row_pack = 0;
            for (int k = 0; k < 4; k++) {
                float crackle = oct1.f2[k] - oct1.f1[k];
                float caustic = worley_smin(oct1.f1[k], oct2.f1[k] * 0.7f, 0.18f);
                float caustic_glow = 1.0f - caustic;
                caustic_glow = caustic_glow * caustic_glow * caustic_glow;
                float facet = 0.5f * manh.f1[k] + 0.5f * (cheb.f2[k] - cheb.f1[k]);

                uint32_t c_crackle = quant8(crackle * 1.4f);
                uint32_t c_caustic = quant8(caustic_glow);
                uint32_t c_facet   = quant8(facet);
                uint32_t c_f1      = quant8(oct1.f1[k]);
                uint32_t px_rgba = (c_crackle << 24) | (c_caustic << 16) | (c_facet << 8) | c_f1;
                row_pack ^= px_rgba;
                h = fnv1a_u32(h, px_rgba);
            }
            h = fnv1a_u32(h, row_pack);
        }
    }
    return h;
}
