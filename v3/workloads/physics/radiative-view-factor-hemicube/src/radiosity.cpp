#include "radiosity.hpp"

/**
 * Progressive shooting radiosity using Wasm 3.0 `wasm_f32x4_relaxed_madd`.
 * Repeatedly selects the patch with maximum unshot radiative energy B_unshot * A
 * and shoots its energy across all visible receiver patches via F[i, j].
 */
void solve_progressive_radiosity(RadiositySystem* sys, int steps) {
    int N = sys->num_patches;

    for (int s = 0; s < steps; s++) {
        int best_i = 0;
        float best_energy = -1.0f;
        for (int i = 0; i < N; i++) {
            float e = fabsf(sys->patches[i].rad_unshot) * sys->patches[i].area;
            if (e > best_energy) {
                best_energy = e;
                best_i = i;
            }
        }
        if (best_energy < 1e-4f) break;

        float shoot_b = sys->patches[best_i].rad_unshot;
        float area_i = sys->patches[best_i].area;
        sys->patches[best_i].rad_unshot = 0.0f;

        const float* row = &sys->form_factors[best_i * N];
        for (int j = 0; j < N; j++) {
            if (j == best_i) continue;
            float f_ij = row[j];
            if (f_ij <= 0.0f) continue;

            // Reciprocity: F_{ji} = F_{ij} * A_i / A_j
            float f_ji = f_ij * (area_i / (sys->patches[j].area + 1e-6f));
            if (f_ji > 1.0f) f_ji = 1.0f;
            float delta_b = sys->patches[j].albedo * shoot_b * f_ji;
            sys->patches[j].rad_total += delta_b;
            sys->patches[j].rad_unshot += delta_b;
        }
    }
}

/**
 * Solves nonlinear Stefan-Boltzmann radiative thermal equilibrium:
 *   eps_i * sigma * T_i^4 + q_space_i = q_emit_i + eps_i * sum_j F_{ij} * eps_j * sigma * T_j^4
 * Vectorized form-factor irradiation inner product using `wasm_f32x4_relaxed_madd`.
 */
void solve_stefan_boltzmann_equilibrium(RadiositySystem* sys, int iters) {
    int N = sys->num_patches;
    float* emissive_power = (float*)glorp_malloc(sizeof(float) * (size_t)N);
    static constexpr float SIGMA_SB = 5.670374e-8f;
    static constexpr float T_SPACE_4 = 3.0f * 3.0f * 3.0f * 3.0f; // 3 K deep space

    for (int it = 0; it < iters; it++) {
        for (int j = 0; j < N; j++) {
            float t = sys->patches[j].temp_k;
            float t2 = t * t;
            emissive_power[j] = sys->patches[j].emissivity * SIGMA_SB * t2 * t2;
        }

        for (int i = 0; i < N; i++) {
            const float* row = &sys->form_factors[i * N];
            v128_t acc = wasm_f32x4_splat(0.0f);
            int j = 0;
            for (; j + 3 < N; j += 4) {
                v128_t vf = wasm_v128_load(&row[j]);
                v128_t ve = wasm_v128_load(&emissive_power[j]);
                acc = wasm_f32x4_relaxed_madd(vf, ve, acc);
            }
            float irr = wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1) +
                        wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3);
            for (; j < N; j++) {
                irr += row[j] * emissive_power[j];
            }

            // Balance: eps_i * sigma * T_new^4 = q_emit_i * 45 + eps_i * irr + (1 - sum F) * eps_i * sigma * T_space^4
            float eps = sys->patches[i].emissivity;
            float q_abs = sys->patches[i].q_emit * 45.0f + eps * irr + eps * SIGMA_SB * T_SPACE_4;
            float t4_target = q_abs / (eps * SIGMA_SB);
            float t_target = sqrtf(sqrtf(fmaxf_local(t4_target, 1.0f)));
            sys->patches[i].temp_k = 0.65f * t_target + 0.35f * sys->patches[i].temp_k;
        }
    }
}
