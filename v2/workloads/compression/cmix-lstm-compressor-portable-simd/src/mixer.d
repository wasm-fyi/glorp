module mixer;

import math_fixed;

@nogc nothrow:

enum NUM_INPUTS = 9;    /* 8 context models + 1 online ByteLstm predictor */
enum MIX_CONTEXTS = 64; /* indexed by (match_active, byte_class, bit_pos) */
enum APM_BINS = 33;     /* piecewise linear interpolation over stretched prob [-2048..2048] */
enum APM_CTXS = 64;

struct LogisticMixer {
@nogc nothrow:
    /* Fixed-point Q10 weights per mixer context */
    int[NUM_INPUTS][MIX_CONTEXTS] w;
    int[MIX_CONTEXTS] bias;

    /* Secondary Symbol Estimation / Adaptive Probability Map (APM) */
    int[APM_BINS][APM_CTXS] apm;

    /* Cached state for online gradient update */
    int[NUM_INPUTS] last_stretched;
    int last_ctx;
    int last_mix_p;
    int last_apm_ctx;
    int last_apm_bin;
    int last_apm_w;

    void reset() {
        /* Initialize mixer weights giving healthy priors to higher-order, match, and LSTM models */
        static immutable int[NUM_INPUTS] init_w = [
            128, 192, 256, 320, 320, 256, 384, 192, 320
        ];
        for (int c = 0; c < MIX_CONTEXTS; c++) {
            bias[c] = 0;
            for (int i = 0; i < NUM_INPUTS; i++) {
                w[c][i] = init_w[i];
            }
        }
        /* Initialize APM table linearly to identity squash curve */
        for (int c = 0; c < APM_CTXS; c++) {
            for (int b = 0; b < APM_BINS; b++) {
                int d = (b - 16) * 128;
                apm[c][b] = squashLogit(d) << 4; /* 16-bit internal precision */
            }
        }
        last_ctx = 0;
        last_mix_p = 2048;
        last_apm_ctx = 0;
        last_apm_bin = 16;
        last_apm_w = 0;
    }

    int predict(const ref int[8] ctx_probs, int lstm_prob, int mix_ctx, int apm_ctx) {
        last_ctx = mix_ctx & (MIX_CONTEXTS - 1);
        for (int i = 0; i < 8; i++) {
            last_stretched[i] = stretchProb(ctx_probs[i]);
        }
        last_stretched[8] = stretchProb(lstm_prob);

        /* Logistic dot product in 64-bit to prevent overflow */
        long dot = cast(long)bias[last_ctx] << 8;
        for (int i = 0; i < NUM_INPUTS; i++) {
            dot += cast(long)w[last_ctx][i] * cast(long)last_stretched[i];
        }
        int logit = cast(int)(dot >> 11);
        int pm = squashLogit(logit);
        last_mix_p = pm;

        /* Stage-2 APM (Secondary Symbol Estimation) interpolation */
        int st = stretchProb(pm) + 2048; /* [0..4095] */
        int bin = st >> 7;               /* [0..31] */
        if (bin > 31) bin = 31;
        int frac = st & 127;             /* [0..127] */

        last_apm_ctx = apm_ctx & (APM_CTXS - 1);
        last_apm_bin = bin;
        last_apm_w = frac;

        int p0 = apm[last_apm_ctx][bin];
        int p1 = apm[last_apm_ctx][bin + 1];
        int p_apm = ((p0 * (128 - frac) + p1 * frac) >> 11); /* back to [1..4095] */

        /* Blend 75% mixer + 25% APM for smooth calibration */
        int final_p = (pm * 3 + p_apm) >> 2;
        if (final_p < 1) final_p = 1;
        if (final_p > 4095) final_p = 4095;
        return final_p;
    }

    void update(int bit) {
        /* Gradient descent on logistic mixer weights: err in [-4095..4095] */
        int err = (bit != 0 ? 4096 : 0) - last_mix_p;
        int c = last_ctx;

        bias[c] += err >> 6;
        if (bias[c] > 4096) bias[c] = 4096;
        if (bias[c] < -4096) bias[c] = -4096;

        for (int i = 0; i < NUM_INPUTS; i++) {
            long grad = cast(long)err * cast(long)last_stretched[i];
            int delta = cast(int)(grad >> 16);
            int nw = w[c][i] + delta;
            if (nw > 4096) nw = 4096;
            if (nw < -1024) nw = -1024;
            w[c][i] = nw;
        }

        /* Update adjacent APM bins proportionally */
        int target = bit != 0 ? 65520 : 16;
        int ac = last_apm_ctx;
        int b = last_apm_bin;
        apm[ac][b]     += (target - apm[ac][b]) >> 5;
        apm[ac][b + 1] += (target - apm[ac][b + 1]) >> 5;
    }
}
