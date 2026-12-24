extern int benchmark() {
    int *prev_cnt = (int *)1024;
    int *total_lo = (int *)2048;
    int *wraps = (int *)3072;
    int *peak_rate = (int *)4096;
    int n_if = 64;
    int i;
    int tick;
    int seed = 64738291;
    int acc = -2128831035;

    for (i = 0; i < n_if; i++) {
        seed = seed * 1664525 + 1013904223;
        prev_cnt[i] = (seed >> 16) & 65535;
        total_lo[i] = 0;
        wraps[i] = 0;
        peak_rate[i] = 0;
    }

    for (tick = 0; tick < 256; tick++) {
        int dt = 5 + (tick & 3);
        for (i = 0; i < n_if; i++) {
            int raw_inc;
            int cur_cnt;
            int delta;
            int rate;

            seed = seed * 1664525 + 1013904223;
            raw_inc = ((seed >> 16) & 16383) + 512 + (i * 47);
            cur_cnt = (prev_cnt[i] + raw_inc) & 65535;

            if (cur_cnt >= prev_cnt[i]) {
                delta = cur_cnt - prev_cnt[i];
            } else {
                delta = (65536 - prev_cnt[i]) + cur_cnt;
                wraps[i]++;
            }
            prev_cnt[i] = cur_cnt;
            total_lo[i] += delta;
            rate = delta / dt;
            if (rate > peak_rate[i]) {
                peak_rate[i] = rate;
            }
        }
    }

    for (i = 0; i < n_if; i++) {
        acc = (acc ^ (total_lo[i] + wraps[i] * 997 + peak_rate[i] * 13)) * 16777619;
    }
    return acc;
}
