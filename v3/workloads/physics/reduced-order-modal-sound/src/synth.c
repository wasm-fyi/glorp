#include "modal_sound.h"

/**
 * Tail-recursive event-force accumulator across active ContactEvents using Wasm 3.0 `musttail`.
 */
static float accumulate_events_tail(
    const ContactEvent* events,
    int32_t idx,
    int32_t num_events,
    int32_t sample_n,
    float* out_node_forces
) {
    if (idx >= num_events) {
        return out_node_forces[0] + out_node_forces[1] + out_node_forces[2] + out_node_forces[3];
    }
    const ContactEvent* ev = &events[idx];
    if (sample_n >= ev->start_sample && sample_n < ev->end_sample) {
        float f = ev->amplitude * modal_eval_exciter(ev->kind, sample_n, ev->start_sample, ev->param);
        out_node_forces[ev->contact_node & 3] += f;
    }
    __attribute__((musttail))
    return accumulate_events_tail(events, idx + 1, num_events, sample_n, out_node_forces);
}

/**
 * Synthesizes modal vibration audio with Wasm 3.0 relaxed-SIMD 4-mode parallel IIR oscillators:
 *   y0[m..m+3] = a1 * y1 + a2 * y2 + drive
 */
void synthesize_events(
    ModalBank* bank,
    const ContactEvent* events,
    int32_t num_events,
    float* out_pcm,
    int32_t num_samples
) {
    for (int32_t n = 0; n < num_samples; n++) {
        float node_f[NUM_CHANNELS] = {0.0f, 0.0f, 0.0f, 0.0f};
        float total_f = accumulate_events_tail(events, 0, num_events, n, node_f);

        v128_t f0 = wasm_f32x4_splat(node_f[0]);
        v128_t f1 = wasm_f32x4_splat(node_f[1]);
        v128_t f2 = wasm_f32x4_splat(node_f[2]);
        v128_t f3 = wasm_f32x4_splat(node_f[3]);

        v128_t acc_sum = wasm_f32x4_splat(0.0f);

        if (total_f != 0.0f) {
            for (int m = 0; m < NUM_MODES; m += 4) {
                v128_t g0 = wasm_v128_load(&bank->gains[0][m]);
                v128_t g1 = wasm_v128_load(&bank->gains[1][m]);
                v128_t g2 = wasm_v128_load(&bank->gains[2][m]);
                v128_t g3 = wasm_v128_load(&bank->gains[3][m]);

                v128_t drv = wasm_f32x4_mul(g0, f0);
                drv = wasm_f32x4_relaxed_madd(g1, f1, drv);
                drv = wasm_f32x4_relaxed_madd(g2, f2, drv);
                drv = wasm_f32x4_relaxed_madd(g3, f3, drv);

                v128_t va1 = wasm_v128_load(&bank->a1[m]);
                v128_t va2 = wasm_v128_load(&bank->a2[m]);
                v128_t vy1 = wasm_v128_load(&bank->y1[m]);
                v128_t vy2 = wasm_v128_load(&bank->y2[m]);

                v128_t step = wasm_f32x4_relaxed_madd(va1, vy1, drv);
                v128_t vy0 = wasm_f32x4_relaxed_madd(va2, vy2, step);

                wasm_v128_store(&bank->y2[m], vy1);
                wasm_v128_store(&bank->y1[m], vy0);
                acc_sum = wasm_f32x4_add(acc_sum, vy0);
            }
        } else {
            for (int m = 0; m < NUM_MODES; m += 4) {
                v128_t va1 = wasm_v128_load(&bank->a1[m]);
                v128_t va2 = wasm_v128_load(&bank->a2[m]);
                v128_t vy1 = wasm_v128_load(&bank->y1[m]);
                v128_t vy2 = wasm_v128_load(&bank->y2[m]);

                v128_t vy0 = wasm_f32x4_relaxed_madd(va1, vy1, wasm_f32x4_mul(va2, vy2));
                wasm_v128_store(&bank->y2[m], vy1);
                wasm_v128_store(&bank->y1[m], vy0);
                acc_sum = wasm_f32x4_add(acc_sum, vy0);
            }
        }

        out_pcm[n] = wasm_f32x4_extract_lane(acc_sum, 0) +
                     wasm_f32x4_extract_lane(acc_sum, 1) +
                     wasm_f32x4_extract_lane(acc_sum, 2) +
                     wasm_f32x4_extract_lane(acc_sum, 3);
    }
}
