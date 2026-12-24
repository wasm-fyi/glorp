extern int benchmark() {
    int *w_min = (int *)1024;
    int *w_max = (int *)1280;
    int *w_sum = (int *)1536;
    int *w_cnt = (int *)1792;
    int n_win = 32;
    int i;
    int ts;
    int val;
    int w;
    int rng = 123456789;
    int checksum = 314159265;

    for (i = 0; i < n_win; i = i + 1) {
        w_min[i] = 2147483647;
        w_max[i] = -2147483647;
        w_sum[i] = 0;
        w_cnt[i] = 0;
    }

    for (i = 0; i < 1536; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        ts = ((i * 5) >> 2) + (((rng >> 16) & 127) - 64);
        if (ts < 0) {
            ts = 0;
        }
        if (ts >= 2048) {
            ts = 2047;
        }
        w = ts >> 6;
        val = ((rng >> 8) & 1023) - 512;
        if (val < w_min[w]) {
            w_min[w] = val;
        }
        if (val > w_max[w]) {
            w_max[w] = val;
        }
        w_sum[w] = w_sum[w] + val;
        w_cnt[w] = w_cnt[w] + 1;
    }

    for (i = 0; i < n_win; i = i + 1) {
        if (w_cnt[i] > 0) {
            checksum = (checksum * 16777619) ^ (w_sum[i] + w_min[i] * 7 + w_max[i] * 13 + w_cnt[i]);
        }
    }
    return checksum;
}
