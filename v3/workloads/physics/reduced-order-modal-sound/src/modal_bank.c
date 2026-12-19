#include "modal_sound.h"

void init_modal_bank(ModalBank* bank, int32_t material_id) {
    float base_f = 220.0f;
    float ray_alpha = 2.0f;
    float ray_beta = 1.8e-6f;
    float spread = 1.0f;

    if (material_id == MAT_STEEL_BELL) {
        base_f = 280.0f;
        ray_alpha = 1.1f;
        ray_beta = 1.2e-6f;
        spread = 1.045f;
    } else if (material_id == MAT_ALUMINUM_PLATE) {
        base_f = 165.0f;
        ray_alpha = 3.8f;
        ray_beta = 3.6e-6f;
        spread = 1.062f;
    } else {
        base_f = 540.0f;
        ray_alpha = 0.85f;
        ray_beta = 9.0e-7f;
        spread = 1.055f;
    }

    const float dt = 1.0f / SAMPLE_RATE;
    const float nyquist_limit = SAMPLE_RATE * 0.46f;

    float f_cur = base_f;
    for (int m = 0; m < NUM_MODES; m++) {
        // Inharmonic structural eigenfrequency progression (Chladni / Rayleigh-Ritz spacing)
        float ratio = 1.0f + 0.032f * sinf(0.73f * (float)m) + 0.015f * cosf(1.31f * (float)m);
        float f_raw = f_cur * ratio;
        f_cur *= spread;

        float f_safe = modal_guard_nyquist(f_raw, nyquist_limit);
        bank->freq[m] = f_safe;

        float omega = 2.0f * (float)M_PI * f_safe;
        float zeta = 0.5f * (ray_alpha / omega + ray_beta * omega);
        if (zeta < 0.00025f) zeta = 0.00025f;
        if (zeta > 0.15f) zeta = 0.15f;

        float r = expf(-zeta * omega * dt);
        float omega_d = omega * sqrtf(1.0f - zeta * zeta);
        bank->a1[m] = 2.0f * r * cosf(omega_d * dt);
        bank->a2[m] = -(r * r);
        bank->y1[m] = 0.0f;
        bank->y2[m] = 0.0f;

        // Spatial mode-shape participation gains across 4 impact nodes
        for (int ch = 0; ch < NUM_CHANNELS; ch++) {
            float node_phase = (float)(ch + 1) * 0.67f * (float)(m + 1);
            float g = sinf(node_phase) * (1.0f / (1.0f + 0.045f * (float)m));
            bank->gains[ch][m] = g;
        }
        bank->active_gain[m] = 0.0f;
    }
}

void reset_modal_states(ModalBank* bank) {
    for (int m = 0; m < NUM_MODES; m++) {
        bank->y1[m] = 0.0f;
        bank->y2[m] = 0.0f;
        bank->active_gain[m] = 0.0f;
    }
}
