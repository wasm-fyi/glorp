#include "gmm_em.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline float next_uniform_f(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 40;
    return ((float)u + 0.5f) / 16777216.0f;
}

static inline float next_normal_f(uint64_t *rng) {
    float u1 = next_uniform_f(rng);
    float u2 = next_uniform_f(rng);
    return sqrtf(-2.0f * logf(u1)) * cosf(6.28318530718f * u2);
}

static inline float asinh_cofactor(float x, float cofactor) {
    float z = x / cofactor;
    return logf(z + sqrtf(z * z + 1.0f));
}

// 8 immune populations across 12 channels:
// 0:FSC-A, 1:FSC-H, 2:SSC-A, 3:CD45, 4:CD3, 5:CD4, 6:CD8, 7:CD19, 8:CD14, 9:CD56, 10:HLA-DR, 11:LiveDead
static const float POP_CENTERS[GMM_K][FCS_DIM] = {
    // CD4+ T cells (28%)
    { 550.0f, 540.0f, 220.0f, 4200.0f, 3800.0f, 4100.0f,   80.0f,   60.0f,   70.0f,   90.0f,  180.0f,   40.0f },
    // CD8+ T cells (18%)
    { 570.0f, 558.0f, 240.0f, 4300.0f, 3700.0f,   90.0f, 4400.0f,   65.0f,   75.0f,  210.0f,  220.0f,   45.0f },
    // B cells (14%)
    { 530.0f, 520.0f, 210.0f, 4100.0f,   85.0f,   70.0f,   75.0f, 3900.0f,   80.0f,   60.0f, 3400.0f,   50.0f },
    // NK cells (10%)
    { 610.0f, 595.0f, 310.0f, 4050.0f,  110.0f,   65.0f,  420.0f,   70.0f,   85.0f, 3600.0f,  350.0f,   55.0f },
    // Monocytes (12%)
    { 820.0f, 800.0f, 640.0f, 4600.0f,   90.0f,  480.0f,   80.0f,   90.0f, 4500.0f,  120.0f, 2900.0f,   60.0f },
    // Dendritic cells (5%)
    { 760.0f, 745.0f, 480.0f, 3900.0f,   80.0f,  250.0f,   90.0f,  110.0f,  260.0f,  140.0f, 4800.0f,   65.0f },
    // Doublets (7%) - FSC-A much larger than FSC-H
    {1120.0f, 640.0f, 490.0f, 6800.0f, 3200.0f, 2100.0f, 1900.0f, 1600.0f,  400.0f,  300.0f, 1200.0f,  180.0f },
    // Debris / Dead (6%) - low scatter, LiveDead bright
    { 190.0f, 185.0f, 130.0f,  380.0f,  120.0f,  110.0f,  115.0f,  105.0f,  110.0f,  100.0f,  130.0f, 4900.0f }
};

static const int32_t POP_CUM_WEIGHTS[GMM_K] = { 28, 46, 60, 70, 82, 87, 94, 100 };

void fcs_synthesize_and_transform(FcsDataset *ds) {
    uint64_t rng = 0xFC5DA7A04B128831ULL;
    memset(ds->chan_mean, 0, sizeof(ds->chan_mean));
    memset(ds->chan_std, 0, sizeof(ds->chan_std));

    for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
        int32_t w = (int32_t)(glorp_splitmix64(&rng) % 100ULL);
        int32_t pop = 0;
        while (pop < GMM_K - 1 && w >= POP_CUM_WEIGHTS[pop]) {
            ++pop;
        }
        ds->true_pop[n] = (uint8_t)pop;

        float *row = &ds->data[n * FCS_DIM];
        float common_size = next_normal_f(&rng); // shared cell-size latent factor
        float common_act  = next_normal_f(&rng); // shared activation state

        for (int32_t d = 0; d < FCS_DIM; ++d) {
            float center = POP_CENTERS[pop][d];
            float raw;
            if (d < 3) {
                float scale = 0.08f * center + 18.0f;
                raw = center + scale * (0.65f * common_size + 0.55f * next_normal_f(&rng));
                row[d] = raw / 300.0f;
            } else {
                float scale = 0.22f * center + 35.0f;
                float corr = (d == 4 || d == 5 || d == 6) ? 0.30f * common_act : 0.20f * common_size;
                raw = center + scale * (corr + 0.85f * next_normal_f(&rng));
                row[d] = asinh_cofactor(raw, 150.0f);
            }
            ds->chan_mean[d] += row[d];
        }
    }

    for (int32_t d = 0; d < FCS_DIM; ++d) {
        ds->chan_mean[d] /= (float)FCS_N_EVENTS;
    }
    for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
        const float *row = &ds->data[n * FCS_DIM];
        for (int32_t d = 0; d < FCS_DIM; ++d) {
            float diff = row[d] - ds->chan_mean[d];
            ds->chan_std[d] += diff * diff;
        }
    }
    for (int32_t d = 0; d < FCS_DIM; ++d) {
        ds->chan_std[d] = sqrtf(ds->chan_std[d] / (float)FCS_N_EVENTS + 1e-6f);
    }
    for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
        float *row = &ds->data[n * FCS_DIM];
        for (int32_t d = 0; d < FCS_DIM; ++d) {
            row[d] = (row[d] - ds->chan_mean[d]) / ds->chan_std[d];
        }
    }
}
