extern int benchmark() {
    int *tokens = (int *)1024;
    int *cap = (int *)2048;
    int *rate = (int *)3072;
    int *last_t = (int *)4096;
    int n = 64;
    int i;
    for (i = 0; i < n; i = i + 1) {
        cap[i] = 32 + ((i * 13) & 63);
        rate[i] = 2 + (i & 7);
        tokens[i] = cap[i];
        last_t[i] = 0;
    }

    int seed = 13579;
    int now = 0;
    int admitted = 0;
    int rejected = 0;
    int acc = 0;

    for (i = 0; i < 1200; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int tenant = (seed >> 16) & 63;
        now = now + 1 + ((seed >> 8) & 3);
        int cost = 4 + ((seed >> 12) & 15);

        int dt = now - last_t[tenant];
        if (dt > 0) {
            int refill = (dt * rate[tenant]) >> 2;
            int nt = tokens[tenant] + refill;
            if (nt > cap[tenant]) {
                nt = cap[tenant];
            }
            tokens[tenant] = nt;
            last_t[tenant] = now;
        }

        if (tokens[tenant] >= cost) {
            tokens[tenant] = tokens[tenant] - cost;
            admitted = admitted + 1;
            acc = (acc * 31 + tenant + cost) ^ tokens[tenant];
        } else {
            rejected = rejected + 1;
            acc = acc ^ (tenant * 17 + rejected);
        }
    }

    int rem = 0;
    for (i = 0; i < n; i = i + 1) {
        rem = rem + tokens[i] * (i + 1);
    }
    return acc ^ (admitted * 1009) ^ (rejected * 37) ^ rem;
}
