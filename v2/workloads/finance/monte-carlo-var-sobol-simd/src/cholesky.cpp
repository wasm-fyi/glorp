#include "cholesky.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace glorp::qmc {

// Asset classes across 16 risk factors:
// 0..3: Equities (US Large, US Tech, EU, EM)
// 4..6: Rates (US 2Y, US 10Y, US 30Y)
// 7..8: Credit Spreads (IG, HY)
// 9..11: FX (EURUSD, USDJPY, GBPUSD)
// 12..14: Commodities (WTI Oil, Gold, Copper)
// 15: Implied Vol Factor (VIX)
static constexpr int ASSET_GROUP[NUM_ASSETS] = {
    0, 0, 0, 0,
    1, 1, 1,
    2, 2,
    3, 3, 3,
    4, 4, 4,
    5
};

void build_asset_correlation(bool crisis_regime, CholeskyMatrix &out) {
    memset(&out, 0, sizeof(CholeskyMatrix));

    // 6-factor loadings: [GlobalRisk, EquityStyle, Rates, Credit, FX, Commodity]
    // Guarantees C = B*B^T + diag(1 - ||b_i||^2) is strictly symmetric positive definite.
    static constexpr double B_NORM[NUM_ASSETS][6] = {
        { 0.72,  0.50,  0.05,  0.10,  0.05,  0.05}, // 0: US Large
        { 0.68,  0.56,  0.00,  0.05,  0.05,  0.00}, // 1: US Tech
        { 0.70,  0.46,  0.06,  0.12,  0.12,  0.06}, // 2: EU Eq
        { 0.66,  0.44,  0.02,  0.18,  0.18,  0.14}, // 3: EM Eq
        { 0.08,  0.02,  0.88, -0.06,  0.04,  0.00}, // 4: US 2Y
        { 0.10,  0.04,  0.92, -0.04,  0.03,  0.02}, // 5: US 10Y
        { 0.08,  0.04,  0.86, -0.02,  0.02,  0.02}, // 6: US 30Y
        { 0.52,  0.18,  0.12,  0.64,  0.04,  0.04}, // 7: IG Credit
        { 0.60,  0.22,  0.04,  0.60,  0.06,  0.06}, // 8: HY Credit
        { 0.24,  0.08,  0.10,  0.06,  0.76,  0.08}, // 9: EURUSD
        { 0.20,  0.06, -0.25,  0.04,  0.70,  0.04}, // 10: USDJPY
        { 0.26,  0.10,  0.08,  0.08,  0.74,  0.06}, // 11: GBPUSD
        { 0.28,  0.10, -0.04,  0.08,  0.10,  0.68}, // 12: WTI Oil
        { 0.10, -0.04,  0.28,  0.02,  0.22,  0.62}, // 13: Gold
        { 0.34,  0.12,  0.02,  0.10,  0.12,  0.66}, // 14: Copper
        {-0.76, -0.40, -0.04, -0.18, -0.06, -0.06}, // 15: VIX Implied Vol
    };

    for (int i = 0; i < NUM_ASSETS; i++) {
        out.corr[i][i] = 1.0;
        for (int j = i + 1; j < NUM_ASSETS; j++) {
            double dot = 0.0;
            for (int f = 0; f < 6; f++) {
                double bi = B_NORM[i][f];
                double bj = B_NORM[j][f];
                if (crisis_regime) {
                    if (f == 0) {
                        // Flight-to-quality: rates flip negative vs global risk-on in crisis
                        if (ASSET_GROUP[i] == 1) bi = -0.32;
                        else bi *= 1.12;
                        if (ASSET_GROUP[j] == 1) bj = -0.32;
                        else bj *= 1.12;
                    }
                }
                dot += bi * bj;
            }
            if (dot > 0.94) dot = 0.94;
            if (dot < -0.94) dot = -0.94;
            out.corr[i][j] = dot;
            out.corr[j][i] = dot;
        }
    }
}

bool factorize_cholesky(CholeskyMatrix &mat) {
    memset(mat.L_f64, 0, sizeof(mat.L_f64));
    memset(mat.L_f32, 0, sizeof(mat.L_f32));

    for (int i = 0; i < NUM_ASSETS; i++) {
        for (int j = 0; j <= i; j++) {
            double sum = mat.corr[i][j];
            for (int k = 0; k < j; k++) {
                sum -= mat.L_f64[i][k] * mat.L_f64[j][k];
            }
            if (i == j) {
                if (sum <= 1.0e-12) return false;
                mat.L_f64[i][j] = sqrt(sum);
            } else {
                mat.L_f64[i][j] = sum / mat.L_f64[j][j];
            }
            mat.L_f32[i][j] = static_cast<float>(mat.L_f64[i][j]);
        }
    }

    double max_err = 0.0;
    for (int i = 0; i < NUM_ASSETS; i++) {
        for (int j = 0; j <= i; j++) {
            double dot = 0.0;
            for (int k = 0; k <= j; k++) {
                dot += mat.L_f64[i][k] * mat.L_f64[j][k];
            }
            double err = fabs(dot - mat.corr[i][j]);
            if (err > max_err) max_err = err;
        }
    }
    mat.max_recon_err = max_err;
    return true;
}

void correlate_normals_4x(const CholeskyMatrix &mat, const float *z_in, float *x_out) {
    for (int i = 0; i < NUM_ASSETS; i++) {
        v128_t acc = wasm_f32x4_splat(0.0f);
        for (int j = 0; j <= i; j++) {
            v128_t v_l = wasm_f32x4_splat(mat.L_f32[i][j]);
            v128_t v_z = wasm_v128_load(&z_in[j * 4]);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(v_l, v_z));
        }
        wasm_v128_store(&x_out[i * 4], acc);
    }
}

} // namespace glorp::qmc
