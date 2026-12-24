extern int benchmark() {
    int *w = (int *)1024;
    int *v = (int *)2048;
    int *dp = (int *)4096;
    int n = 48;
    int cap = 320;
    int inst;
    int seed = 13579135;
    int acc = -2128831035;

    for (inst = 0; inst < 24; inst++) {
        int i;
        int c;
        for (i = 0; i < n; i++) {
            seed = seed * 1664525 + 1013904223;
            w[i] = ((seed >> 16) & 31) + 4;
            seed = seed * 1664525 + 1013904223;
            v[i] = ((seed >> 16) & 127) + 10;
        }
        for (c = 0; c <= cap; c++) {
            dp[c] = 0;
        }
        for (i = 0; i < n; i++) {
            int wi = w[i];
            int vi = v[i];
            for (c = cap; c >= wi; c--) {
                int cand = dp[c - wi] + vi;
                if (cand > dp[c]) {
                    dp[c] = cand;
                }
            }
        }
        acc = (acc ^ dp[cap]) * 16777619;
        acc = (acc ^ dp[cap >> 1]) * 16777619;
    }
    return acc;
}
