extern int benchmark() {
    int *state = (int *)1024;
    int *breach_cnt = (int *)2048;
    int *clear_cnt = (int *)3072;
    int *cooldown = (int *)4096;
    int *fires = (int *)5120;
    int ch = 64;
    int i;
    int t;
    int seed = 42424242;
    int acc = -2128831035;

    for (i = 0; i < ch; i++) {
        state[i] = 0;
        breach_cnt[i] = 0;
        clear_cnt[i] = 0;
        cooldown[i] = 0;
        fires[i] = 0;
    }

    for (t = 0; t < 512; t++) {
        for (i = 0; i < ch; i++) {
            int val;
            int hi_th = 700 + (i & 7) * 20;
            int lo_th = 580 + (i & 7) * 20;
            seed = seed * 1664525 + 1013904223;
            val = ((seed >> 16) & 1023);
            if (((t >> 4) + i) & 3) val += 140;

            if (cooldown[i] > 0) cooldown[i]--;

            if (state[i] == 0) {
                if (val >= hi_th) {
                    breach_cnt[i]++;
                    if (breach_cnt[i] >= 3 && cooldown[i] == 0) {
                        state[i] = 1;
                        breach_cnt[i] = 0;
                        clear_cnt[i] = 0;
                        fires[i]++;
                    }
                } else {
                    breach_cnt[i] = 0;
                }
            } else {
                if (val <= lo_th) {
                    clear_cnt[i]++;
                    if (clear_cnt[i] >= 4) {
                        state[i] = 0;
                        clear_cnt[i] = 0;
                        cooldown[i] = 6;
                    }
                } else {
                    clear_cnt[i] = 0;
                }
            }
        }
    }

    for (i = 0; i < ch; i++) {
        acc = (acc ^ (fires[i] * 97 + state[i] * 13 + cooldown[i])) * 16777619;
    }
    return acc;
}
