module lstm;

import math_fixed;

@nogc nothrow:

enum LSTM_HIDDEN = 24;
enum LSTM_INPUT  = 16;
enum LSTM_CONCAT = LSTM_INPUT + LSTM_HIDDEN; /* 40 */
enum LSTM_HORIZON = 4;
enum HSOFTMAX_NODES = 256; /* indices 1..255 used for 8-bit byte tree */

struct LstmStepCache {
    float[LSTM_CONCAT] x;
    float[LSTM_HIDDEN] f_gate;
    float[LSTM_HIDDEN] i_gate;
    float[LSTM_HIDDEN] g_gate;
    float[LSTM_HIDDEN] o_gate;
    float[LSTM_HIDDEN] c_prev;
    float[LSTM_HIDDEN] c_cur;
    float[LSTM_HIDDEN] tanh_c;
}

struct ByteLstm {
@nogc nothrow:
    /* Gate weights [gate][hidden][concat]: 0=f, 1=i, 2=g, 3=o */
    float[LSTM_CONCAT][LSTM_HIDDEN][4] w_gate;
    float[LSTM_HIDDEN][4] b_gate;

    /* Hierarchical binary-tree output layer for byte bit-prefixes 1..255 */
    float[LSTM_HIDDEN][HSOFTMAX_NODES] w_out;
    float[HSOFTMAX_NODES] b_out;

    /* Current recurrent state */
    float[LSTM_HIDDEN] h;
    float[LSTM_HIDDEN] c;
    float[LSTM_HIDDEN] dh_byte;

    /* BPTT history ring buffer */
    LstmStepCache[LSTM_HORIZON] hist;
    int hist_pos;
    int hist_len;

    /* Previous byte tracking for input feature extraction */
    ubyte prev_byte;
    ubyte prev_byte2;
    int run_len;
    uint step_count;

    void reset(ulong seed) {
        /* Zero recurrent state & history */
        for (int j = 0; j < LSTM_HIDDEN; j++) {
            h[j] = 0.0f;
            c[j] = 0.0f;
            dh_byte[j] = 0.0f;
        }
        hist_pos = 0;
        hist_len = 0;
        prev_byte = 0;
        prev_byte2 = 0;
        run_len = 0;
        step_count = 0;

        /* Deterministic Xavier-scaled initialization */
        ulong rng = seed ^ 0x9E3779B97F4A7C15UL;
        float scale_gate = 0.18f;
        for (int g = 0; g < 4; g++) {
            for (int j = 0; j < LSTM_HIDDEN; j++) {
                /* Positive forget-gate bias (+0.6) helps retain long-range byte context */
                b_gate[g][j] = (g == 0) ? 0.6f : 0.0f;
                for (int k = 0; k < LSTM_CONCAT; k++) {
                    rng = mixHash64(rng + 0x9E3779B97F4A7C15UL);
                    int s = cast(int)(rng & 0xFFFF) - 32768;
                    w_gate[g][j][k] = (cast(float)s / 32768.0f) * scale_gate;
                }
            }
        }
        float scale_out = 0.12f;
        for (int n = 0; n < HSOFTMAX_NODES; n++) {
            b_out[n] = 0.0f;
            for (int j = 0; j < LSTM_HIDDEN; j++) {
                rng = mixHash64(rng + 0xBF58476D1CE4E5B9UL);
                int s = cast(int)(rng & 0xFFFF) - 32768;
                w_out[n][j] = (cast(float)s / 32768.0f) * scale_out;
            }
        }
    }

    /* Advance LSTM one byte step after observing previous byte */
    void forwardByte(ubyte b) {
        if (b == prev_byte) {
            if (run_len < 16) run_len++;
        } else {
            run_len = 0;
        }

        LstmStepCache* sc = &hist[hist_pos];

        /* 16-dim input features from observed byte + local byte dynamics */
        for (int bit = 0; bit < 8; bit++) {
            sc.x[bit] = ((b >> (7 - bit)) & 1) ? 1.0f : -1.0f;
        }
        sc.x[8]  = (b >= 'a' && b <= 'z') ? 1.0f : -0.25f;
        sc.x[9]  = (b >= 'A' && b <= 'Z') ? 1.0f : -0.25f;
        sc.x[10] = (b >= '0' && b <= '9') ? 1.0f : -0.25f;
        sc.x[11] = (b == ' ' || b == '\n' || b == '\t') ? 1.0f : -0.25f;
        sc.x[12] = (b == '{' || b == '}' || b == '"' || b == ':' || b == ',' || b == ';') ? 1.0f : -0.25f;
        sc.x[13] = (cast(float)(cast(int)b - cast(int)prev_byte)) / 128.0f;
        sc.x[14] = (cast(float)run_len) / 8.0f - 0.5f;
        sc.x[15] = (b == prev_byte2) ? 1.0f : -0.25f;

        /* Concatenate previous hidden state h */
        for (int j = 0; j < LSTM_HIDDEN; j++) {
            sc.x[LSTM_INPUT + j] = h[j];
            sc.c_prev[j] = c[j];
        }

        /* Compute 4 LSTM gates */
        for (int j = 0; j < LSTM_HIDDEN; j++) {
            float sf = b_gate[0][j];
            float si = b_gate[1][j];
            float sg = b_gate[2][j];
            float so = b_gate[3][j];
            for (int k = 0; k < LSTM_CONCAT; k++) {
                float xk = sc.x[k];
                sf += w_gate[0][j][k] * xk;
                si += w_gate[1][j][k] * xk;
                sg += w_gate[2][j][k] * xk;
                so += w_gate[3][j][k] * xk;
            }
            float fg = fastSigmoid(sf);
            float ig = fastSigmoid(si);
            float gg = fastTanh(sg);
            float og = fastSigmoid(so);

            float c_new = fg * sc.c_prev[j] + ig * gg;
            if (c_new > 6.0f) c_new = 6.0f;
            if (c_new < -6.0f) c_new = -6.0f;
            float tc = fastTanh(c_new);

            sc.f_gate[j] = fg;
            sc.i_gate[j] = ig;
            sc.g_gate[j] = gg;
            sc.o_gate[j] = og;
            sc.c_cur[j]  = c_new;
            sc.tanh_c[j] = tc;

            c[j] = c_new;
            h[j] = og * tc;
            dh_byte[j] = 0.0f;
        }

        prev_byte2 = prev_byte;
        prev_byte = b;
        hist_pos = (hist_pos + 1) % LSTM_HORIZON;
        if (hist_len < LSTM_HORIZON) hist_len++;
        step_count++;
    }

    /* Predict probability p(bit=1 | byte_prefix c0 in 1..255, h) in [1..4095] */
    int predictBit(int c0) const {
        int node = c0 & 255;
        if (node == 0) node = 1;
        float logit = b_out[node];
        for (int j = 0; j < LSTM_HIDDEN; j++) {
            logit += w_out[node][j] * h[j];
        }
        float p = fastSigmoid(logit);
        int pi = cast(int)(p * 4096.0f + 0.5f);
        if (pi < 1) pi = 1;
        if (pi > 4095) pi = 4095;
        return pi;
    }

    /* Online hierarchical-softmax bit update; accumulates hidden gradient dh_byte */
    void updateBit(int c0, int bit, int pred_p) {
        int node = c0 & 255;
        if (node == 0) node = 1;
        float err = cast(float)bit - (cast(float)pred_p / 4096.0f);
        float lr_out = 0.085f;
        b_out[node] += lr_out * err;
        if (b_out[node] > 5.0f) b_out[node] = 5.0f;
        if (b_out[node] < -5.0f) b_out[node] = -5.0f;

        for (int j = 0; j < LSTM_HIDDEN; j++) {
            float w = w_out[node][j];
            dh_byte[j] += err * w;
            float nw = w + lr_out * err * h[j];
            if (nw > 4.0f) nw = 4.0f;
            if (nw < -4.0f) nw = -4.0f;
            w_out[node][j] = nw;
        }
    }

    /* Truncated BPTT back through LSTM gates at the end of each byte */
    void backpropByte() {
        if (hist_len == 0) return;

        float[LSTM_HIDDEN] dh;
        float[LSTM_HIDDEN] dc_next;
        for (int j = 0; j < LSTM_HIDDEN; j++) {
            float g = dh_byte[j];
            if (g > 2.0f) g = 2.0f;
            if (g < -2.0f) g = -2.0f;
            dh[j] = g;
            dc_next[j] = 0.0f;
        }

        float lr_gate = 0.025f;
        int steps = hist_len < LSTM_HORIZON ? hist_len : LSTM_HORIZON;
        int idx = (hist_pos + LSTM_HORIZON - 1) % LSTM_HORIZON;

        for (int t = 0; t < steps; t++) {
            LstmStepCache* sc = &hist[idx];
            float[LSTM_HIDDEN] dh_prev;
            for (int j = 0; j < LSTM_HIDDEN; j++) dh_prev[j] = 0.0f;

            for (int j = 0; j < LSTM_HIDDEN; j++) {
                float fg = sc.f_gate[j];
                float ig = sc.i_gate[j];
                float gg = sc.g_gate[j];
                float og = sc.o_gate[j];
                float tc = sc.tanh_c[j];

                float do_pre = dh[j] * tc * og * (1.0f - og);
                float dc = dh[j] * og * (1.0f - tc * tc) + dc_next[j];
                float df_pre = dc * sc.c_prev[j] * fg * (1.0f - fg);
                float di_pre = dc * gg * ig * (1.0f - ig);
                float dg_pre = dc * ig * (1.0f - gg * gg);

                /* Propagate cell gradient to previous step */
                dc_next[j] = dc * fg;

                b_gate[0][j] += lr_gate * df_pre;
                b_gate[1][j] += lr_gate * di_pre;
                b_gate[2][j] += lr_gate * dg_pre;
                b_gate[3][j] += lr_gate * do_pre;

                for (int k = 0; k < LSTM_CONCAT; k++) {
                    float xk = sc.x[k];
                    if (k >= LSTM_INPUT) {
                        int hj = k - LSTM_INPUT;
                        dh_prev[hj] += df_pre * w_gate[0][j][k]
                                     + di_pre * w_gate[1][j][k]
                                     + dg_pre * w_gate[2][j][k]
                                     + do_pre * w_gate[3][j][k];
                    }
                    w_gate[0][j][k] += lr_gate * df_pre * xk;
                    w_gate[1][j][k] += lr_gate * di_pre * xk;
                    w_gate[2][j][k] += lr_gate * dg_pre * xk;
                    w_gate[3][j][k] += lr_gate * do_pre * xk;
                }
            }

            /* Clip propagated dh for next BPTT step */
            for (int j = 0; j < LSTM_HIDDEN; j++) {
                float v = dh_prev[j];
                if (v > 1.5f) v = 1.5f;
                if (v < -1.5f) v = -1.5f;
                dh[j] = v;
            }
            idx = (idx + LSTM_HORIZON - 1) % LSTM_HORIZON;
        }
    }

    ulong stateDigest() const {
        ulong acc = 14695981039346656037UL;
        for (int j = 0; j < LSTM_HIDDEN; j++) {
            int qh = cast(int)(h[j] * 16384.0f);
            int qc = cast(int)(c[j] * 16384.0f);
            acc = fnv1a64U64(acc, cast(ulong)(cast(uint)qh) | (cast(ulong)(cast(uint)qc) << 32));
        }
        return acc;
    }
}
