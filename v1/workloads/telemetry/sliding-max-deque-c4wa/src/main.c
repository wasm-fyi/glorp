extern int benchmark() {
    int *vals = (int *)1024;
    int *dq_max = (int *)18432;
    int *dq_min = (int *)35840;
    int n = 4096;
    int win = 64;
    int i;
    int seed = 87654321;
    int max_h = 0;
    int max_t = 0;
    int min_h = 0;
    int min_t = 0;
    int acc = -2128831035;

    for (i = 0; i < n; i++) {
        seed = seed * 1664525 + 1013904223;
        vals[i] = ((seed >> 16) & 4095) - 2048 + ((i & 127) << 2);
    }

    for (i = 0; i < n; i++) {
        int v = vals[i];
        int expire = i - win;

        for (; max_h < max_t && dq_max[max_h] <= expire; ) {
            max_h++;
        }
        for (; max_h < max_t && vals[dq_max[max_t - 1]] <= v; ) {
            max_t--;
        }
        dq_max[max_t] = i;
        max_t++;

        for (; min_h < min_t && dq_min[min_h] <= expire; ) {
            min_h++;
        }
        for (; min_h < min_t && vals[dq_min[min_t - 1]] >= v; ) {
            min_t--;
        }
        dq_min[min_t] = i;
        min_t++;

        if (i >= win - 1) {
            int wmax = vals[dq_max[max_h]];
            int wmin = vals[dq_min[min_h]];
            acc = (acc ^ ((wmax - wmin) * 31 + wmax)) * 16777619;
        }
    }
    return acc;
}
