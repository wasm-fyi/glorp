#include "cahn_hilliard.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

namespace ch {

static inline float prng_uniform(uint64_t *state) {
    uint64_t z = glorp_splitmix64(state);
    // Deterministic [-1, 1] in exact 24-bit mantissa steps
    int32_t q = static_cast<int32_t>((z >> 40) & 0xFFFFu) - 32768;
    return static_cast<float>(q) / 32768.0f;
}

bool init_simulation(SimulationState &st, const SimParams &params) {
    st.params = params;
    int dims[2] = { GRID_N, GRID_N };
    st.fft_fwd = kiss_fftnd_alloc(dims, 2, 0, nullptr, nullptr);
    st.fft_inv = kiss_fftnd_alloc(dims, 2, 1, nullptr, nullptr);
    if (!st.fft_fwd || !st.fft_inv) {
        return false;
    }

    const float two_pi_over_l = (2.0f * 3.14159265358979323846f) / params.domain_len;
    const float inv_nn = 1.0f / static_cast<float>(GRID_CELLS);

    for (int ky_i = 0; ky_i < GRID_N; ++ky_i) {
        int ky_signed = (ky_i <= GRID_N / 2) ? ky_i : (ky_i - GRID_N);
        float ky = static_cast<float>(ky_signed) * two_pi_over_l;
        for (int kx_i = 0; kx_i < GRID_N; ++kx_i) {
            int kx_signed = (kx_i <= GRID_N / 2) ? kx_i : (kx_i - GRID_N);
            float kx = static_cast<float>(kx_signed) * two_pi_over_l;

            float k2 = kx * kx + ky * ky;
            float k4 = k2 * k2;
            int idx = ky_i * GRID_N + kx_i;
            st.k2_grid[idx] = k2;

            float denom = 1.0f + params.dt * params.mobility * (params.stab_s * k2 + params.kappa * k4);
            float inv_denom = (1.0f / denom) * inv_nn;

            float a = (1.0f + params.dt * params.mobility * params.stab_s * k2) * inv_denom;
            float b = (-params.dt * params.mobility * k2) * inv_denom;

            st.num_mul[2 * idx + 0] = a;
            st.num_mul[2 * idx + 1] = a;
            st.rhs_mul[2 * idx + 0] = b;
            st.rhs_mul[2 * idx + 1] = b;
        }
    }

    uint64_t rng = params.seed;
    double sum = 0.0;
    for (int i = 0; i < GRID_CELLS; ++i) {
        float noise = 0.05f * prng_uniform(&rng);
        st.phi[i] = params.mean_phi + noise;
        sum += static_cast<double>(st.phi[i]);
    }
    // Enforce exact initial mean concentration
    float drift = static_cast<float>(sum / static_cast<double>(GRID_CELLS)) - params.mean_phi;
    for (int i = 0; i < GRID_CELLS; ++i) {
        st.phi[i] -= drift;
    }

    return true;
}

static void step_once(SimulationState &st) {
    // 1. Evaluate double-well chemical potential derivative f'(phi) = phi^3 - phi
    //    using Wasm 3.0 relaxed-simd fused multiply-add (f32x4.relaxed_madd).
    for (int i = 0; i < GRID_CELLS; i += 4) {
        v128_t phi_v = wasm_v128_load(&st.phi[i]);
        v128_t phi2 = wasm_f32x4_mul(phi_v, phi_v);
        v128_t fp = wasm_f32x4_relaxed_madd(phi_v, phi2, wasm_f32x4_neg(phi_v));
        wasm_v128_store(&st.fprime[i], fp);
    }

    // 2. Pack phi and f'(phi) into complex buffers and run 2D forward FFT
    for (int i = 0; i < GRID_CELLS; ++i) {
        st.buf_in[i].r = st.phi[i];
        st.buf_in[i].i = 0.0f;
    }
    kiss_fftnd(st.fft_fwd, st.buf_in, st.buf_phi_hat);

    for (int i = 0; i < GRID_CELLS; ++i) {
        st.buf_in[i].r = st.fprime[i];
        st.buf_in[i].i = 0.0f;
    }
    kiss_fftnd(st.fft_fwd, st.buf_in, st.buf_fp_hat);

    // 3. Semi-implicit fourth-order biharmonic spectral stabilization update:
    //    phi_hat^{n+1} = num_mul * phi_hat^n + rhs_mul * fp_hat^n
    const float *phi_hat_f = reinterpret_cast<const float *>(st.buf_phi_hat);
    const float *fp_hat_f  = reinterpret_cast<const float *>(st.buf_fp_hat);
    float *out_f           = reinterpret_cast<float *>(st.buf_out);

    for (int j = 0; j < GRID_CELLS * 2; j += 4) {
        v128_t ph = wasm_v128_load(&phi_hat_f[j]);
        v128_t fh = wasm_v128_load(&fp_hat_f[j]);
        v128_t nm = wasm_v128_load(&st.num_mul[j]);
        v128_t rm = wasm_v128_load(&st.rhs_mul[j]);

        v128_t term = wasm_f32x4_mul(rm, fh);
        v128_t upd  = wasm_f32x4_relaxed_madd(nm, ph, term);
        wasm_v128_store(&out_f[j], upd);
    }

    // 4. Inverse 2D FFT back to physical concentration grid (normalization folded into num_mul/rhs_mul)
    kiss_fftnd(st.fft_inv, st.buf_out, st.buf_in);
    for (int i = 0; i < GRID_CELLS; ++i) {
        st.phi[i] = st.buf_in[i].r;
    }
}

void run_steps_tail(SimulationState &st, int steps_remaining) {
    if (steps_remaining <= 0) {
        return;
    }
    step_once(st);
    __attribute__((musttail))
    return run_steps_tail(st, steps_remaining - 1);
}

SimMetrics measure_metrics(SimulationState &st) {
    SimMetrics m{};
    double mass = 0.0;
    double bulk_e = 0.0;
    const float h = st.params.domain_len / static_cast<float>(GRID_N);
    const float cell_area = h * h;

    for (int i = 0; i < GRID_CELLS; ++i) {
        double p = static_cast<double>(st.phi[i]);
        mass += p * static_cast<double>(cell_area);
        double well = p * p - 1.0;
        bulk_e += 0.25 * well * well * static_cast<double>(cell_area);
        st.buf_in[i].r = st.phi[i];
        st.buf_in[i].i = 0.0f;
    }

    kiss_fftnd(st.fft_fwd, st.buf_in, st.buf_phi_hat);
    double inv_nn = 1.0 / static_cast<double>(GRID_CELLS);
    double grad_e = 0.0;
    double sum_k_s = 0.0;
    double sum_s = 0.0;

    for (int idx = 0; idx < GRID_CELLS; ++idx) {
        double re = static_cast<double>(st.buf_phi_hat[idx].r) * inv_nn;
        double im = static_cast<double>(st.buf_phi_hat[idx].i) * inv_nn;
        double s_k = re * re + im * im;
        double k2 = static_cast<double>(st.k2_grid[idx]);
        grad_e += 0.5 * static_cast<double>(st.params.kappa) * k2 * s_k * static_cast<double>(GRID_CELLS) * static_cast<double>(cell_area);
        if (idx > 0) {
            sum_k_s += sqrt(k2) * s_k;
            sum_s += s_k;
        }
    }

    m.initial_mass = mass;
    m.final_mass = mass;
    m.initial_energy = bulk_e + grad_e;
    m.final_energy = bulk_e + grad_e;
    m.mean_k_scale = (sum_s > 1e-18) ? (sum_k_s / sum_s) : 0.0;

    // 8x8 coarse spatial block averages quantized to integer fixed-point
    int32_t coarse[64];
    for (int by = 0; by < 8; ++by) {
        for (int bx = 0; bx < 8; ++bx) {
            double acc = 0.0;
            for (int dy = 0; dy < 8; ++dy) {
                for (int dx = 0; dx < 8; ++dx) {
                    int y = by * 8 + dy;
                    int x = bx * 8 + dx;
                    acc += static_cast<double>(st.phi[y * GRID_N + x]);
                }
            }
            coarse[by * 8 + bx] = static_cast<int32_t>((acc / 64.0) * 10000.0);
        }
    }
    m.coarse_hash = XXH64(coarse, sizeof(coarse), st.params.seed);
    return m;
}

} // namespace ch
