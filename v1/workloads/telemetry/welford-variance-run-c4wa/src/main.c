extern int benchmark() {
    int *samples = (int *)1024;
    int n = 1024;
    int batch;
    int seed = 27182818;
    int acc = -2128831035;

    for (batch = 0; batch < 24; batch++) {
        int i;
        int base = 50000 + batch * 173;
        int count = 0;
        int mean_q8 = 0;
        int m2_q4 = 0;
        int var_q4;

        for (i = 0; i < n; i++) {
            int noise;
            seed = seed * 1664525 + 1013904223;
            noise = ((seed >> 16) & 511) - 256;
            samples[i] = base + noise + ((i & 15) * 3);
        }

        for (i = 0; i < n; i++) {
            int x_q8 = samples[i] << 8;
            int delta;
            int delta2;
            count++;
            delta = x_q8 - mean_q8;
            mean_q8 = mean_q8 + (delta / count);
            delta2 = x_q8 - mean_q8;
            m2_q4 = m2_q4 + (((delta >> 6) * (delta2 >> 6)) >> 4);
        }

        var_q4 = m2_q4 / (count - 1);
        acc = (acc ^ (mean_q8 + var_q4 * 31)) * 16777619;
    }
    return acc;
}
