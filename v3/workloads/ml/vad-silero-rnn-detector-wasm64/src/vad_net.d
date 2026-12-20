module vad_net;

import dsp_math;

extern(C) @nogc nothrow:

enum int SAMPLE_RATE = 16000;
enum int CHUNK_SAMPLES = 512;     // 32 ms @ 16 kHz
enum int CONTEXT_SAMPLES = 64;    // 4 ms lookback overlap
enum int TOTAL_WIN = CHUNK_SAMPLES + CONTEXT_SAMPLES; // 576
enum int FFT_SIZE = 256;
enum int FFT_BINS = 129;
enum int STFT_FRAMES = 4;         // 4 overlapping 256-sample frames (hop=106)
enum int N_BANDS = 24;
enum int HIDDEN_DIM = 32;

struct VadWeights {
    float[FFT_SIZE] hann;
    // Causal Conv1D stem:
    // Layer 1: 24 -> 32, k=3, stride=1 (4 frames -> 4 frames)
    float[32 * 24 * 3] conv1_w;
    float[32] conv1_b;
    // Layer 2: 32 -> 32, k=3, stride=2 (4 frames -> 2 frames)
    float[32 * 32 * 3] conv2_w;
    float[32] conv2_b;
    // Layer 3: 32 -> 32, k=3, stride=1 (2 frames -> 2 frames)
    float[32 * 32 * 3] conv3_w;
    float[32] conv3_b;
    // Layer 4: 32 -> 32, k=3, stride=2 (2 frames -> 1 frame)
    float[32 * 32 * 3] conv4_w;
    float[32] conv4_b;

    // Stateful LSTM: input_dim=32, hidden=32, 4 gates (i, f, g, o) => 128 x 64
    float[4 * HIDDEN_DIM * HIDDEN_DIM] lstm_wi;
    float[4 * HIDDEN_DIM * HIDDEN_DIM] lstm_wh;
    float[4 * HIDDEN_DIM] lstm_b;

    // Output projection head: 32 -> 1
    float[HIDDEN_DIM] out_w;
    float out_b;
}

struct VadState {
    float[CONTEXT_SAMPLES] context;
    float[HIDDEN_DIM] h;
    float[HIDDEN_DIM] c;
    float[N_BANDS] prev_bands;
    bool in_speech;
    int silence_hangover;
    int speech_segments;
    float smoothed_prob;
}

private float prng_weight(ref ulong rng, float scale) {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL;
    uint u = cast(uint)(rng >> 33);
    float f = (cast(float)u / 2147483648.0f) - 0.5f;
    return f * scale;
}

void vad_init_weights(VadWeights* w) {
    for (int i = 0; i < FFT_SIZE; i++) {
        w.hann[i] = 0.5f * (1.0f - dsp_cosf(cast(float)(TWO_PI * cast(double)i / cast(double)(FFT_SIZE - 1))));
    }

    ulong rng = 0x517EC0DE12345678UL;

    // Conv1: sensitive to speech formant bands (bands 1..16 ~ 200Hz..4500Hz)
    for (int oc = 0; oc < 32; oc++) {
        w.conv1_b[oc] = -0.04f;
        for (int ic = 0; ic < N_BANDS; ic++) {
            float band_prior = (ic >= 1 && ic <= 16) ? 0.14f : -0.05f;
            for (int k = 0; k < 3; k++) {
                float val = prng_weight(rng, 0.18f) + band_prior * ((oc & 3) == 0 ? 1.0f : 0.35f);
                w.conv1_w[(oc * N_BANDS + ic) * 3 + k] = val;
            }
        }
    }

    void init_conv32(float* cw, float* cb, float scale, float bias) {
        for (int oc = 0; oc < 32; oc++) {
            cb[oc] = bias;
            for (int ic = 0; ic < 32; ic++) {
                for (int k = 0; k < 3; k++) {
                    float diag = (oc == ic) ? 0.18f : 0.0f;
                    cw[(oc * 32 + ic) * 3 + k] = prng_weight(rng, scale) + diag;
                }
            }
        }
    }

    init_conv32(w.conv2_w.ptr, w.conv2_b.ptr, 0.15f, -0.02f);
    init_conv32(w.conv3_w.ptr, w.conv3_b.ptr, 0.15f, -0.02f);
    init_conv32(w.conv4_w.ptr, w.conv4_b.ptr, 0.15f, -0.01f);

    // LSTM weights (gates order: i, f, g, o)
    for (int g = 0; g < 4; g++) {
        for (int r = 0; r < HIDDEN_DIM; r++) {
            // Bias forget gate positively (+0.8) for temporal stability
            w.lstm_b[g * HIDDEN_DIM + r] = (g == 1) ? 0.8f : ((g == 0 || g == 3) ? -0.15f : 0.0f);
            for (int c = 0; c < HIDDEN_DIM; c++) {
                float wi_prior = ((r & 3) == 0 && (c & 3) == 0 && g == 2) ? 0.22f : 0.0f;
                w.lstm_wi[(g * HIDDEN_DIM + r) * HIDDEN_DIM + c] = prng_weight(rng, 0.24f) + wi_prior;
                float wh_diag = (r == c && g == 1) ? 0.20f : 0.0f;
                w.lstm_wh[(g * HIDDEN_DIM + r) * HIDDEN_DIM + c] = prng_weight(rng, 0.18f) + wh_diag;
            }
        }
    }

    // Output projection: positive alignment with speech-active channels, negative bias so silence < 0.2
    for (int i = 0; i < HIDDEN_DIM; i++) {
        w.out_w[i] = ((i & 1) == 0 ? 0.35f : 0.18f) + prng_weight(rng, 0.15f);
    }
    w.out_b = -1.65f;
}

void vad_reset_state(VadState* st) {
    memset(st, 0, VadState.sizeof);
}

private void extract_stft_bands(const(VadWeights)* w, VadState* st, const(float)* chunk,
                                float[N_BANDS * STFT_FRAMES]* out_feats) {
    float[TOTAL_WIN] buf;
    memcpy(buf.ptr, st.context.ptr, CONTEXT_SAMPLES * float.sizeof);
    memcpy(buf.ptr + CONTEXT_SAMPLES, chunk, CHUNK_SAMPLES * float.sizeof);
    // Save trailing context for next chunk
    memcpy(st.context.ptr, buf.ptr + CHUNK_SAMPLES, CONTEXT_SAMPLES * float.sizeof);

    float[FFT_SIZE] re;
    float[FFT_SIZE] im;
    enum int HOP = 106; // 106*3 + 256 = 574 <= 576

    for (int f = 0; f < STFT_FRAMES; f++) {
        int off = f * HOP;
        for (int i = 0; i < FFT_SIZE; i++) {
            re[i] = buf[off + i] * w.hann[i];
            im[i] = 0.0f;
        }
        fft256(re.ptr, im.ptr);

        // Compress 129 bins into 24 quasi-mel spectral bands
        for (int b = 0; b < N_BANDS; b++) {
            int lo = 1 + (b * 120) / N_BANDS;
            int hi = 1 + ((b + 1) * 120) / N_BANDS;
            if (hi <= lo) hi = lo + 1;
            if (hi > FFT_BINS) hi = FFT_BINS;
            float energy = 0.0f;
            for (int k = lo; k < hi; k++) {
                float mag = dsp_sqrtf(re[k] * re[k] + im[k] * im[k]);
                energy += mag;
            }
            energy /= cast(float)(hi - lo);
            float log_e = dsp_logf(1.0f + 8.0f * energy);
            (*out_feats)[b * STFT_FRAMES + f] = log_e;
            st.prev_bands[b] = log_e;
        }
    }
}

private void causal_conv1d_relu(const(float)* x, int in_c, int in_t,
                              const(float)* weight, const(float)* bias,
                              int out_c, int stride, float* y, int out_t) {
    for (int oc = 0; oc < out_c; oc++) {
        float b = bias[oc];
        for (int ot = 0; ot < out_t; ot++) {
            int t_end = ot * stride;
            float acc = b;
            for (int ic = 0; ic < in_c; ic++) {
                const(float)* x_row = x + ic * in_t;
                const(float)* w_ker = weight + (oc * in_c + ic) * 3;
                // Causal kernel taps: t_end - 2, t_end - 1, t_end
                for (int k = 0; k < 3; k++) {
                    int it = t_end - (2 - k);
                    if (it >= 0 && it < in_t) {
                        acc += x_row[it] * w_ker[k];
                    }
                }
            }
            y[oc * out_t + ot] = acc > 0.0f ? acc : 0.0f;
        }
    }
}

float vad_process_chunk(const(VadWeights)* w, VadState* st, const(float)* chunk) {
    float[N_BANDS * STFT_FRAMES] feat0;
    extract_stft_bands(w, st, chunk, &feat0);

    // 4-layer causal Conv1D stem: (24,4) -> (32,4) -> (32,2) -> (32,2) -> (32,1)
    float[32 * 4] buf1;
    float[32 * 2] buf2;
    float[32 * 2] buf3;
    float[32 * 1] buf4;

    causal_conv1d_relu(feat0.ptr, N_BANDS, 4, w.conv1_w.ptr, w.conv1_b.ptr, 32, 1, buf1.ptr, 4);
    causal_conv1d_relu(buf1.ptr, 32, 4, w.conv2_w.ptr, w.conv2_b.ptr, 32, 2, buf2.ptr, 2);
    causal_conv1d_relu(buf2.ptr, 32, 2, w.conv3_w.ptr, w.conv3_b.ptr, 32, 1, buf3.ptr, 2);
    causal_conv1d_relu(buf3.ptr, 32, 2, w.conv4_w.ptr, w.conv4_b.ptr, 32, 2, buf4.ptr, 1);

    // Stateful LSTM step
    float[4 * HIDDEN_DIM] gates;
    for (int g = 0; g < 4; g++) {
        for (int r = 0; r < HIDDEN_DIM; r++) {
            float acc = w.lstm_b[g * HIDDEN_DIM + r];
            const(float)* wi = w.lstm_wi.ptr + (g * HIDDEN_DIM + r) * HIDDEN_DIM;
            const(float)* wh = w.lstm_wh.ptr + (g * HIDDEN_DIM + r) * HIDDEN_DIM;
            for (int c = 0; c < HIDDEN_DIM; c++) {
                acc += wi[c] * buf4[c] + wh[c] * st.h[c];
            }
            gates[g * HIDDEN_DIM + r] = acc;
        }
    }

    for (int r = 0; r < HIDDEN_DIM; r++) {
        float i_gate = dsp_sigmoidf(gates[0 * HIDDEN_DIM + r]);
        float f_gate = dsp_sigmoidf(gates[1 * HIDDEN_DIM + r]);
        float g_gate = dsp_tanhf(gates[2 * HIDDEN_DIM + r]);
        float o_gate = dsp_sigmoidf(gates[3 * HIDDEN_DIM + r]);
        float nc = f_gate * st.c[r] + i_gate * g_gate;
        st.c[r] = nc;
        st.h[r] = o_gate * dsp_tanhf(nc);
    }

    // Classifier head
    float logit = w.out_b;
    for (int r = 0; r < HIDDEN_DIM; r++) {
        logit += w.out_w[r] * st.h[r];
    }
    float prob = dsp_sigmoidf(logit);
    st.smoothed_prob = 0.35f * st.smoothed_prob + 0.65f * prob;

    // Dual-threshold hangover state machine
    if (!st.in_speech) {
        if (st.smoothed_prob >= 0.55f) {
            st.in_speech = true;
            st.silence_hangover = 0;
            st.speech_segments++;
        }
    } else {
        if (st.smoothed_prob < 0.35f) {
            st.silence_hangover++;
            if (st.silence_hangover >= 4) {
                st.in_speech = false;
                st.silence_hangover = 0;
            }
        } else {
            st.silence_hangover = 0;
        }
    }

    return prob;
}
