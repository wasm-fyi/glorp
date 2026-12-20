#include "glorp_shim.h"
#include "nipals.hpp"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static double synth_unit_normal(uint64_t *rng) {
    double s = 0.0;
    for (int i = 0; i < 6; i++) {
        double u = static_cast<double>(glorp_splitmix64(rng) & 0xFFFFFFULL) / 16777216.0;
        s += u - 0.5;
    }
    return s * 1.41421356237;
}

static void generate_chemometric_spectra(uint64_t *rng, pls::Matrix &x, pls::Matrix &y) {
    /* 5 underlying latent chemical analytes + overlapping spectral Gaussians + collinearity */
    const uint32_t K_LATENT = 5u;
    uint32_t n = x.rows;
    uint32_t p = x.cols;
    uint32_t q = y.cols;

    pls::Matrix conc = pls::Matrix::create(n, K_LATENT);
    pls::Matrix spectra = pls::Matrix::create(K_LATENT, p);
    pls::Matrix analyte_mix = pls::Matrix::create(K_LATENT, q);

    for (uint32_t i = 0; i < n; i++) {
        double base = synth_unit_normal(rng);
        for (uint32_t k = 0; k < K_LATENT; k++) {
            conc(i, k) = 0.35 * base + 0.85 * synth_unit_normal(rng);
        }
    }

    for (uint32_t k = 0; k < K_LATENT; k++) {
        double center1 = 6.0 + 8.5 * static_cast<double>(k);
        double center2 = 42.0 - 6.0 * static_cast<double>(k);
        for (uint32_t j = 0; j < p; j++) {
            double d1 = (static_cast<double>(j) - center1) / 4.2;
            double d2 = (static_cast<double>(j) - center2) / 5.5;
            spectra(k, j) = exp(-0.5 * d1 * d1) + 0.6 * exp(-0.5 * d2 * d2);
        }
        for (uint32_t t = 0; t < q; t++) {
            analyte_mix(k, t) = 0.7 * cos(0.9 * static_cast<double>(k + 1) + 0.6 * static_cast<double>(t)) +
                                0.3 * static_cast<double>((k + t) & 1);
        }
    }

    for (uint32_t i = 0; i < n; i++) {
        for (uint32_t j = 0; j < p; j++) {
            double s = 0.0;
            for (uint32_t k = 0; k < K_LATENT; k++) s += conc(i, k) * spectra(k, j);
            x(i, j) = s + 0.03 * synth_unit_normal(rng);
        }
        for (uint32_t t = 0; t < q; t++) {
            double s = 0.0;
            for (uint32_t k = 0; k < K_LATENT; k++) s += conc(i, k) * analyte_mix(k, t);
            y(i, t) = s + 0.02 * synth_unit_normal(rng);
        }
    }

    conc.release();
    spectra.release();
    analyte_mix.release();
}

static uint64_t hash_doubles_quantized(const double *buf, uint32_t count, uint64_t seed) {
    int64_t *q = static_cast<int64_t *>(glorp_malloc(count * sizeof(int64_t)));
    if (!q) return 0;
    for (uint32_t i = 0; i < count; i++) {
        double v = buf[i];
        if (v > 1e6) v = 1e6;
        if (v < -1e6) v = -1e6;
        q[i] = static_cast<int64_t>(v * 1048576.0 + (v >= 0.0 ? 0.5 : -0.5));
    }
    uint64_t h = XXH64(q, static_cast<size_t>(count) * sizeof(int64_t), seed);
    glorp_free(q);
    return h;
}

extern "C" __attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0xC4E5D6A7B8910234ULL;
    const uint32_t n_train = 144u;
    const uint32_t n_test = 48u;
    const uint32_t p_vars = 48u;
    const uint32_t q_targets = 3u;
    const uint32_t n_comp = 8u;

    pls::Matrix x_train = pls::Matrix::create(n_train, p_vars);
    pls::Matrix y_train = pls::Matrix::create(n_train, q_targets);
    pls::Matrix x_test = pls::Matrix::create(n_test, p_vars);
    pls::Matrix y_test = pls::Matrix::create(n_test, q_targets);
    pls::Matrix y_pred = pls::Matrix::create(n_test, q_targets);

    generate_chemometric_spectra(&rng, x_train, y_train);
    generate_chemometric_spectra(&rng, x_test, y_test);

    pls::PlsModel model;
    if (!pls::fit_pls2_nipals(x_train, y_train, n_comp, 250u, 1e-10, model)) {
        return 0xDEAD0001ULL;
    }

    /* Verify latent X-score orthogonality: T^T T must be diagonal */
    for (uint32_t a = 0; a < n_comp; a++) {
        for (uint32_t b = a + 1; b < n_comp; b++) {
            double dot_ab = 0.0;
            for (uint32_t i = 0; i < n_train; i++) {
                dot_ab += model.t_scores(i, a) * model.t_scores(i, b);
            }
            if (fabs(dot_ab) > 1e-5) {
                return 0xDEAD0002ULL;
            }
        }
    }

    /* Verify cumulative Y explained variance > 90% */
    double cum_r2y = 0.0;
    for (uint32_t a = 0; a < n_comp; a++) cum_r2y += model.r2_y[a];
    if (cum_r2y < 0.90) {
        return 0xDEAD0003ULL;
    }

    pls::predict_pls2(model, x_test, y_pred);
    double rmsep = pls::compute_rmse(y_test, y_pred);
    if (rmsep > 0.20) {
        return 0xDEAD0004ULL;
    }

    double rmsecv[8] = {};
    pls::cross_validate_pls2(x_train, y_train, n_comp, 4u, rmsecv);
    /* 5-component CV error must improve dramatically over 1-component CV error */
    if (!(rmsecv[4] < rmsecv[0] * 0.5)) {
        return 0xDEAD0005ULL;
    }

    uint64_t h = hash_doubles_quantized(model.b_coef.data, p_vars * q_targets, 0xCAFEBABE12345678ULL);
    h = hash_doubles_quantized(y_pred.data, n_test * q_targets, h);
    h = hash_doubles_quantized(model.vip, p_vars, h);
    h = hash_doubles_quantized(rmsecv, n_comp, h);

    model.release();
    x_train.release();
    y_train.release();
    x_test.release();
    y_test.release();
    y_pred.release();
    return h;
}
