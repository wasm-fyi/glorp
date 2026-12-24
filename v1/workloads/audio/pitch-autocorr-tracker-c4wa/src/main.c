void synth_signal(int *sig, int total) {
    int i;
    int period;
    int phase = 0;
    int val;
    for (i = 0; i < total; i = i + 1) {
        period = 28 + (i >> 6);
        phase = phase + 1;
        if (phase >= period) {
            phase = 0;
        }
        if (phase < (period >> 1)) {
            val = (phase * 1024) / period - 256;
        } else {
            val = ((period - phase) * 1024) / period - 256;
        }
        val = val + (((i * 37) & 63) - 32);
        sig[i] = val;
    }
}

int find_pitch_lag(int *frame, int len, int min_lag, int max_lag, int *best_corr_out) {
    int lag;
    int i;
    int sum;
    int best_lag = min_lag;
    int best_corr = -2147483647;

    for (lag = min_lag; lag <= max_lag; lag = lag + 1) {
        sum = 0;
        for (i = 0; i < len - lag; i = i + 1) {
            sum = sum + ((frame[i] * frame[i + lag]) >> 6);
        }
        if (sum > best_corr) {
            best_corr = sum;
            best_lag = lag;
        }
    }
    *best_corr_out = best_corr;
    return best_lag;
}

extern int benchmark() {
    int *sig = (int *)1024;
    int *best_corr = (int *)12288;
    int total = 2304;
    int f;
    int lag;
    int checksum = 826366246;

    synth_signal(sig, total);

    for (f = 0; f < 16; f = f + 1) {
        lag = find_pitch_lag(sig + f * 128, 256, 16, 100, best_corr);
        checksum = (checksum * 16777619) ^ (lag * 131 + (*best_corr & 65535));
    }
    return checksum;
}
