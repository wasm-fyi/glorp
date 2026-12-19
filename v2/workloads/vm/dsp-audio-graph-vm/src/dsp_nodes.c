#include "dsp_nodes.h"
#include <wasm_simd128.h>
#include <string.h>
#include <math.h>

void dsp_bus_clear(AudioBus* bus) {
    memset(bus->samples, 0, sizeof(bus->samples));
}

void dsp_bus_copy(AudioBus* dst, const AudioBus* src) {
    memcpy(dst->samples, src->samples, sizeof(dst->samples));
}

void dsp_bus_mix_add_simd(AudioBus* dst, const AudioBus* src, float gain) {
    v128_t vg = wasm_f32x4_splat(gain);
    for (int i = 0; i < DSP_BLOCK_SIZE; i += 4) {
        v128_t d = wasm_v128_load(&dst->samples[i]);
        v128_t s = wasm_v128_load(&src->samples[i]);
        wasm_v128_store(&dst->samples[i], wasm_f32x4_add(d, wasm_f32x4_mul(s, vg)));
    }
}

static inline float poly_blep(float t, float dt) {
    if (t < dt) {
        float x = t / dt;
        return x + x - x * x - 1.0f;
    } else if (t > 1.0f - dt) {
        float x = (t - 1.0f) / dt;
        return x * x + x + x + 1.0f;
    }
    return 0.0f;
}

void dsp_biquad_update_lpf(DspNode* n, float cutoff_hz, float q) {
    if (cutoff_hz < 40.0f) cutoff_hz = 40.0f;
    if (cutoff_hz > 18000.0f) cutoff_hz = 18000.0f;
    if (q < 0.5f) q = 0.5f;
    float w0 = 2.0f * (float)M_PI * (cutoff_hz / DSP_SAMPLE_RATE);
    float cw = cosf(w0);
    float sw = sinf(w0);
    float alpha = sw / (2.0f * q);
    float inv_a0 = 1.0f / (1.0f + alpha);
    float one_minus_cw = 1.0f - cw;
    n->b0 = (one_minus_cw * 0.5f) * inv_a0;
    n->b1 = one_minus_cw * inv_a0;
    n->b2 = n->b0;
    n->a1 = (-2.0f * cw) * inv_a0;
    n->a2 = (1.0f - alpha) * inv_a0;
}

static void eval_osc_saw(DspNode* n, AudioBus* out) {
    float ph = n->phase;
    float dt = n->freq_hz / DSP_SAMPLE_RATE;
    float amp = n->amp;
    for (int i = 0; i < DSP_BLOCK_SIZE; ++i) {
        float raw = 2.0f * ph - 1.0f;
        raw -= poly_blep(ph, dt);
        out->samples[i] = raw * amp;
        ph += dt;
        if (ph >= 1.0f) ph -= 1.0f;
    }
    n->phase = ph;
}

// Fast deterministic SIMD128 parabolic + 3rd-order sine approximation on phase in [0, 1)
static void eval_osc_sin_simd(DspNode* n, AudioBus* out) {
    float ph = n->phase;
    float dt = n->freq_hz / DSP_SAMPLE_RATE;
    v128_t v_four = wasm_f32x4_splat(4.0f);
    v128_t v_half = wasm_f32x4_splat(0.5f);
    v128_t v_p225 = wasm_f32x4_splat(0.225f);
    v128_t v_amp = wasm_f32x4_splat(n->amp);
    v128_t v_dt4 = wasm_f32x4_splat(dt * 4.0f);
    v128_t v_one = wasm_f32x4_splat(1.0f);

    float p0 = ph;
    float p1 = p0 + dt; if (p1 >= 1.0f) p1 -= 1.0f;
    float p2 = p1 + dt; if (p2 >= 1.0f) p2 -= 1.0f;
    float p3 = p2 + dt; if (p3 >= 1.0f) p3 -= 1.0f;
    v128_t vph = wasm_f32x4_make(p0, p1, p2, p3);

    for (int i = 0; i < DSP_BLOCK_SIZE; i += 4) {
        // Map [0, 1) -> [-1, 1)
        v128_t x = wasm_f32x4_sub(wasm_f32x4_mul(vph, wasm_f32x4_splat(2.0f)), v_one);
        // Parabolic sine: y = 4*x*(1 - |x|)
        v128_t ax = wasm_f32x4_abs(x);
        v128_t y = wasm_f32x4_mul(v_four, wasm_f32x4_mul(x, wasm_f32x4_sub(v_one, ax)));
        // Refine: y = 0.225*(y*|y| - y) + y
        v128_t ay = wasm_f32x4_abs(y);
        v128_t refined = wasm_f32x4_add(
            y,
            wasm_f32x4_mul(v_p225, wasm_f32x4_sub(wasm_f32x4_mul(y, ay), y))
        );
        wasm_v128_store(&out->samples[i], wasm_f32x4_mul(refined, v_amp));

        vph = wasm_f32x4_add(vph, v_dt4);
        v128_t wrap = wasm_f32x4_ge(vph, v_one);
        vph = wasm_f32x4_sub(vph, wasm_v128_and(wrap, v_one));
        (void)v_half;
    }
    n->phase = wasm_f32x4_extract_lane(vph, 0);
}

static void eval_adsr(DspNode* n, AudioBus* out) {
    float val = n->env_val;
    uint8_t st = n->adsr_stage;
    if (n->gate && st == ADSR_IDLE) st = ADSR_ATTACK;
    if (!n->gate && st != ADSR_IDLE && st != ADSR_RELEASE) st = ADSR_RELEASE;

    for (int i = 0; i < DSP_BLOCK_SIZE; ++i) {
        switch (st) {
        case ADSR_ATTACK:
            val += n->attack_inc;
            if (val >= 1.0f) {
                val = 1.0f;
                st = ADSR_DECAY;
            }
            break;
        case ADSR_DECAY:
            val = n->sustain_lvl + (val - n->sustain_lvl) * n->decay_mul;
            if (val <= n->sustain_lvl + 1e-4f) {
                val = n->sustain_lvl;
                st = ADSR_SUSTAIN;
            }
            break;
        case ADSR_SUSTAIN:
            val = n->sustain_lvl;
            break;
        case ADSR_RELEASE:
            val *= n->release_mul;
            if (val < 1e-5f) {
                val = 0.0f;
                st = ADSR_IDLE;
            }
            break;
        default:
            val = 0.0f;
            break;
        }
        out->samples[i] = val;
    }
    n->env_val = val;
    n->adsr_stage = st;
}

static void eval_biquad(DspNode* n, const AudioBus* in, const AudioBus* cv, AudioBus* out) {
    if (cv != NULL) {
        // Control-rate modulation from first sample of CV bus
        float mod_cutoff = n->cutoff_hz * (0.35f + 1.8f * fabsf(cv->samples[0]));
        dsp_biquad_update_lpf(n, mod_cutoff, n->q_res);
    }
    float b0 = n->b0, b1 = n->b1, b2 = n->b2, a1 = n->a1, a2 = n->a2;
    float z1 = n->z1, z2 = n->z2;
    for (int i = 0; i < DSP_BLOCK_SIZE; ++i) {
        float x = in->samples[i];
        float y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        // Flush denormals for cross-engine bit determinism
        if (fabsf(z1) < 1e-18f) z1 = 0.0f;
        if (fabsf(z2) < 1e-18f) z2 = 0.0f;
        out->samples[i] = y;
    }
    n->z1 = z1;
    n->z2 = z2;
}

static void eval_delay(DspNode* n, const AudioBus* in, AudioBus* out) {
    float* buf = n->delay_buf;
    uint32_t w = n->delay_write;
    uint32_t dlen = n->delay_samples;
    float fb = n->feedback;
    float wet = n->wet_mix;
    float dry = 1.0f - wet;

    for (int i = 0; i < DSP_BLOCK_SIZE; ++i) {
        uint32_t r = (w + DSP_DELAY_CAP - dlen) & (DSP_DELAY_CAP - 1);
        float delayed = buf[r];
        float x = in->samples[i];
        float next_val = x + delayed * fb;
        if (fabsf(next_val) < 1e-18f) next_val = 0.0f;
        buf[w] = next_val;
        out->samples[i] = x * dry + delayed * wet;
        w = (w + 1) & (DSP_DELAY_CAP - 1);
    }
    n->delay_write = w;
}

static void eval_vca_mul_simd(const AudioBus* a, const AudioBus* b, AudioBus* out) {
    for (int i = 0; i < DSP_BLOCK_SIZE; i += 4) {
        v128_t va = wasm_v128_load(&a->samples[i]);
        v128_t vb = wasm_v128_load(&b->samples[i]);
        wasm_v128_store(&out->samples[i], wasm_f32x4_mul(va, vb));
    }
}

static void eval_softclip_simd(const AudioBus* in, AudioBus* out) {
    v128_t v27 = wasm_f32x4_splat(27.0f);
    v128_t v9  = wasm_f32x4_splat(9.0f);
    v128_t vmin = wasm_f32x4_splat(-3.0f);
    v128_t vmax = wasm_f32x4_splat(3.0f);

    for (int i = 0; i < DSP_BLOCK_SIZE; i += 4) {
        v128_t x = wasm_v128_load(&in->samples[i]);
        x = wasm_f32x4_min(wasm_f32x4_max(x, vmin), vmax);
        v128_t x2 = wasm_f32x4_mul(x, x);
        v128_t num = wasm_f32x4_mul(x, wasm_f32x4_add(v27, x2));
        v128_t den = wasm_f32x4_add(v27, wasm_f32x4_mul(v9, x2));
        wasm_v128_store(&out->samples[i], wasm_f32x4_div(num, den));
    }
}

void dsp_eval_node(DspNode* n, AudioBus* buses) {
    AudioBus* out = &buses[n->out_bus];
    const AudioBus* in_a = (n->in_bus_a >= 0) ? &buses[n->in_bus_a] : NULL;
    const AudioBus* in_b = (n->in_bus_b >= 0) ? &buses[n->in_bus_b] : NULL;

    switch (n->kind) {
    case DSP_NODE_OSC_SAW:
        eval_osc_saw(n, out);
        break;
    case DSP_NODE_OSC_SIN:
        eval_osc_sin_simd(n, out);
        break;
    case DSP_NODE_ADSR:
        eval_adsr(n, out);
        break;
    case DSP_NODE_BIQUAD:
        eval_biquad(n, in_a, in_b, out);
        break;
    case DSP_NODE_DELAY:
        eval_delay(n, in_a, out);
        break;
    case DSP_NODE_VCA_MUL:
        eval_vca_mul_simd(in_a, in_b, out);
        break;
    case DSP_NODE_SOFTCLIP:
        eval_softclip_simd(in_a, out);
        break;
    case DSP_NODE_MIX_SUM:
        dsp_bus_copy(out, in_a);
        if (in_b) dsp_bus_mix_add_simd(out, in_b, 0.7f);
        break;
    default:
        dsp_bus_clear(out);
        break;
    }
}
