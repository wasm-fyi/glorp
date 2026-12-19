#include "wdf_triode.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace wdf {

/*
 * Solve N x N linear system M * x = rhs via partial-pivoted Gaussian elimination.
 * Used at initialization to construct the exact passive WDF R-type scattering
 * matrix S = I - 2 * R * B^T * (B * R * B^T)^{-1} * B (or nodal conductance form
 * S = 2 * Q^T * (Q * G * Q^T)^{-1} * Q * G - I).
 */
static bool invert_matrix(int n, const double *A_in, double *A_inv) {
    double M[8][16];
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j < n; ++j) {
            M[i][j] = A_in[i * n + j];
            M[i][n + j] = (i == j) ? 1.0 : 0.0;
        }
    }
    for (int col = 0; col < n; ++col) {
        int piv = col;
        double best = fabs(M[col][col]);
        for (int r = col + 1; r < n; ++r) {
            double v = fabs(M[r][col]);
            if (v > best) { best = v; piv = r; }
        }
        if (best < 1e-18) return false;
        if (piv != col) {
            for (int c = 0; c < 2 * n; ++c) {
                double tmp = M[col][c];
                M[col][c] = M[piv][c];
                M[piv][c] = tmp;
            }
        }
        double inv_diag = 1.0 / M[col][col];
        for (int c = 0; c < 2 * n; ++c) M[col][c] *= inv_diag;
        for (int r = 0; r < n; ++r) {
            if (r == col) continue;
            double factor = M[r][col];
            for (int c = 0; c < 2 * n; ++c) {
                M[r][c] -= factor * M[col][c];
            }
        }
    }
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j < n; ++j) {
            A_inv[i * n + j] = M[i][n + j];
        }
    }
    return true;
}

void init_triode_stage(TriodeStageState &st, double fs_oversampled, double drive_gain) {
    memset(&st, 0, sizeof(st));
    /* Classic 12AX7 common-cathode stage component values */
    const double R_src = 68000.0;     /* Grid stopper + source impedance */
    const double C_in  = 22e-9;       /* Input coupling cap (22 nF) */
    const double R_k   = 1500.0;      /* Cathode bias resistor (1.5 kOhm) */
    const double C_k   = 22e-6;       /* Cathode bypass cap (22 uF) */
    const double C_gp  = 1.7e-12;     /* 12AX7 Miller grid-plate capacitance (1.7 pF) */
    const double R_p   = 100000.0;    /* Plate load resistor (100 kOhm) */
    const double R_gleak = 1000000.0; /* Grid leak resistor (1 MOhm) */

    double T = 1.0 / fs_oversampled;
    /* Trapezoidal bilinear transform WDF port resistances: Rc = T / (2C) */
    double Rc_in = T / (2.0 * C_in);
    double Rc_k  = T / (2.0 * C_k);
    double Rc_gp = T / (2.0 * C_gp);

    RTypeJunction &j = st.junc;
    /* Port resistances adapted for unconditional WDF passivity */
    j.R_in_eq = R_src + Rc_in;
    j.R_k_eq  = (R_k * Rc_k) / (R_k + Rc_k);
    j.R_gp_eq = Rc_gp;
    j.R_p_eq  = R_p;

    j.R[0] = j.R_in_eq;
    j.R[1] = j.R_k_eq;
    j.R[2] = j.R_gp_eq;
    j.R[3] = j.R_p_eq;
    /* Free nonlinear port resistances tuned near linearized operating point */
    j.R[4] = R_gleak * 0.25;
    j.R[5] = 62500.0;

    for (int i = 0; i < NUM_PORTS; ++i) {
        j.G[i] = 1.0 / j.R[i];
    }

    /*
     * Fundamental cut-set / incidence matrix Q (3 independent KCL nodes x 6 ports):
     *   Node 0 (Grid g):     +i0 (from src) + i2 (from Cgp) + i4 (into grid) = 0
     *   Node 1 (Cathode k):  +i1 (from Rk||Ck) - i4 (grid-cathode) - i5 (plate-cathode) = 0
     *   Node 2 (Plate p):    -i2 (from Cgp) + i3 (from B+/Rp) + i5 (into plate) = 0
     * Using v_port = Q^T * e_node, S = 2 * Q^T * (Q * G * Q^T)^{-1} * Q * G - I.
     * Note that S^T * G * S = G holds identically (unitary scattering / lossless junction)!
     */
    const double Q[3][NUM_PORTS] = {
        { 1.0,  0.0,  1.0,  0.0,  1.0,  0.0 },
        { 0.0,  1.0,  0.0,  0.0, -1.0, -1.0 },
        { 0.0,  0.0, -1.0,  1.0,  0.0,  1.0 }
    };

    double QGQ[9] = {0};
    for (int r = 0; r < 3; ++r) {
        for (int c = 0; c < 3; ++c) {
            double sum = 0.0;
            for (int p = 0; p < NUM_PORTS; ++p) {
                sum += Q[r][p] * j.G[p] * Q[c][p];
            }
            QGQ[r * 3 + c] = sum;
        }
    }
    double QGQ_inv[9] = {0};
    invert_matrix(3, QGQ, QGQ_inv);

    /* Compute S = 2 * Q^T * QGQ_inv * Q * G - I */
    double M_node[3][NUM_PORTS];
    for (int r = 0; r < 3; ++r) {
        for (int p = 0; p < NUM_PORTS; ++p) {
            double sum = 0.0;
            for (int c = 0; c < 3; ++c) {
                sum += QGQ_inv[r * 3 + c] * Q[c][p];
            }
            M_node[r][p] = sum * j.G[p];
        }
    }
    for (int i = 0; i < NUM_PORTS; ++i) {
        for (int k = 0; k < NUM_PORTS; ++k) {
            double qt_m = 0.0;
            for (int r = 0; r < 3; ++r) {
                qt_m += Q[r][i] * M_node[r][k];
            }
            j.S[i][k] = 2.0 * qt_m - ((i == k) ? 1.0 : 0.0);
        }
    }

    j.b_plus_wave = 250.0; /* B+ 250 V rail */
    st.params.mu = 100.0;
    st.params.kp = 600.0;
    st.params.kvb = 300.0;
    st.params.kg1 = 1060.0;
    st.params.ex = 1.4;
    st.params.ig_sat = 1.2e-7 * drive_gain;
    st.params.vg_vt = 0.14;
    st.params.rg_series = 1800.0;
    st.params.v_supply = 250.0;

    st.vg_prev = -1.35;
    st.vp_prev = 165.0;
    st.vk_prev = 1.35;
    st.min_plate_voltage = 250.0;
}

void scatter_linear_ports(const RTypeJunction &j, const double a[NUM_PORTS], double b[NUM_PORTS]) {
    /* Vectorized 2-lane f64x2 relaxed_madd scattering matrix-vector multiply */
    for (int i = 0; i < NUM_PORTS; ++i) {
        v128_t acc = wasm_f64x2_splat(0.0);
        for (int k = 0; k < NUM_PORTS; k += 2) {
            v128_t vs = wasm_v128_load(&j.S[i][k]);
            v128_t va = wasm_v128_load(&a[k]);
            acc = wasm_f64x2_relaxed_madd(vs, va, acc);
        }
        b[i] = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    }
}

void init_oversampler(Oversampler4x &os) {
    memset(&os, 0, sizeof(os));
}

/* Symmetric 32-tap linear-phase lowpass prototype partitioned into 4 polyphase branches */
static const float kPolyphaseCoeffs[4][8] = {
    { -0.0021f,  0.0118f, -0.0442f,  0.3015f,  0.3015f, -0.0442f,  0.0118f, -0.0021f },
    { -0.0011f,  0.0085f, -0.0368f,  0.2240f,  0.3712f, -0.0491f,  0.0145f, -0.0028f },
    { -0.0005f,  0.0052f, -0.0256f,  0.1415f,  0.4310f, -0.0468f,  0.0161f, -0.0033f },
    {  0.0002f,  0.0019f, -0.0114f,  0.0628f,  0.4712f, -0.0330f,  0.0141f, -0.0030f }
};

void upsample_4x(Oversampler4x &os, float x, float out4[4]) {
    os.up_idx = (os.up_idx - 1) & 7;
    os.up_hist[os.up_idx] = x;

    float t[8];
    for (int k = 0; k < 8; ++k) {
        t[k] = os.up_hist[(os.up_idx + k) & 7];
    }
    v128_t vt0 = wasm_v128_load(&t[0]);
    v128_t vt1 = wasm_v128_load(&t[4]);

    for (int p = 0; p < 4; ++p) {
        v128_t vc0 = wasm_v128_load(&kPolyphaseCoeffs[p][0]);
        v128_t vc1 = wasm_v128_load(&kPolyphaseCoeffs[p][4]);
        v128_t acc = wasm_f32x4_relaxed_madd(vt0, vc0, wasm_f32x4_mul(vt1, vc1));
        float sum = wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)
                  + wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3);
        out4[p] = sum * 1.88f;
    }
}

float downsample_4x_relaxed(Oversampler4x &os, const float in4[4]) {
    for (int p = 0; p < 4; ++p) {
        os.down_idx = (os.down_idx - 1) & 31;
        os.down_hist[os.down_idx] = in4[p];
    }
    /* Decimate with 16-tap symmetric FIR using relaxed_madd */
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int blk = 0; blk < 4; ++blk) {
        float xbuf[4];
        float cbuf[4];
        for (int k = 0; k < 4; ++k) {
            int idx = blk * 4 + k;
            xbuf[k] = os.down_hist[(os.down_idx + idx) & 31];
            cbuf[k] = kPolyphaseCoeffs[blk][k] * 0.48f + kPolyphaseCoeffs[3 - blk][k] * 0.48f;
        }
        v128_t vx = wasm_v128_load(xbuf);
        v128_t vc = wasm_v128_load(cbuf);
        acc = wasm_f32x4_relaxed_madd(vx, vc, acc);
    }
    return wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)
         + wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3);
}

} /* namespace wdf */
