int softclip_asym(int x, int bias) {
    int v = x + bias;
    int v2;
    int v3;
    if (v > 1024) {
        v = 1024;
    }
    if (v < -1024) {
        v = -1024;
    }
    v2 = (v * v) >> 10;
    v3 = (v2 * v) >> 10;
    return v - (v3 / 3);
}

extern int benchmark() {
    int *lp_state = (int *)1024;
    int *hp_prev_x = (int *)1056;
    int *hp_prev_y = (int *)1088;
    int n;
    int x;
    int low;
    int mid;
    int high;
    int b0;
    int b1;
    int b2;
    int sum;
    int dc_out;
    int checksum = 1904378242;

    lp_state[0] = 0;
    lp_state[1] = 0;
    hp_prev_x[0] = 0;
    hp_prev_y[0] = 0;

    for (n = 0; n < 2048; n = n + 1) {
        x = (((n * 29) & 1023) - 512) + ((((n * 113) & 511) - 256) >> 1);
        lp_state[0] = lp_state[0] + ((x - lp_state[0]) >> 3);
        lp_state[1] = lp_state[1] + ((x - lp_state[1]) >> 1);

        low = lp_state[0];
        mid = lp_state[1] - lp_state[0];
        high = x - lp_state[1];

        b0 = softclip_asym((low * 3) >> 1, 64);
        b1 = softclip_asym((mid * 5) >> 2, -48);
        b2 = softclip_asym((high * 7) >> 2, 32);

        sum = (b0 + b1 + b2) >> 1;
        dc_out = sum - hp_prev_x[0] + ((hp_prev_y[0] * 1014) >> 10);
        hp_prev_x[0] = sum;
        hp_prev_y[0] = dc_out;

        checksum = (checksum * 16777619) ^ dc_out;
    }
    return checksum;
}
