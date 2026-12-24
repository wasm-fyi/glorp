int iabs_f(int x) {
    return x < 0 ? -x : x;
}

extern int benchmark() {
    int *s = (int *)1024;
    int *v = (int *)2048;
    int *mu_s = (int *)3072;
    int *mu_k = (int *)4096;
    int *sin_a = (int *)5120;
    int *cos_a = (int *)6144;
    int n = 32;
    int seed = 12349876;

    sin_a[0] = 64;  cos_a[0] = 248;
    sin_a[1] = 128; cos_a[1] = 222;
    sin_a[2] = 181; cos_a[2] = 181;
    sin_a[3] = 96;  cos_a[3] = 237;
    sin_a[4] = 32;  cos_a[4] = 254;
    sin_a[5] = -64; cos_a[5] = 248;
    sin_a[6] = 150; cos_a[6] = 207;
    sin_a[7] = 20;  cos_a[7] = 255;

    for (int i = 0; i < n; i++) {
        seed = seed * 1664525 + 1013904223;
        s[i] = (i * 190) & 4095;
        v[i] = ((seed >> 20) & 127) - 32;
        mu_s[i] = 70 + ((seed >> 14) & 95);
        mu_k[i] = (mu_s[i] * 3) / 4;
    }

    int stick_cnt = 0;
    int slip_cnt = 0;
    int G = 256;

    for (int step = 0; step < 160; step++) {
        for (int i = 0; i < n; i++) {
            int seg = (s[i] >> 10) & 7;
            int gt = (G * sin_a[seg]) >> 8;
            int nf = (G * cos_a[seg]) >> 8;
            int f_static = (mu_s[i] * nf) >> 8;
            int f_kinetic = (mu_k[i] * nf) >> 8;

            if (v[i] == 0) {
                if (iabs_f(gt) <= f_static) {
                    stick_cnt++;
                } else {
                    slip_cnt++;
                    int dir = gt > 0 ? 1 : -1;
                    v[i] += (gt - dir * f_kinetic) >> 2;
                }
            } else {
                slip_cnt++;
                int old_v = v[i];
                int dir = old_v > 0 ? 1 : -1;
                int acc = gt - dir * f_kinetic;
                int nv = old_v + (acc >> 2);
                if ((old_v > 0 && nv < 0) || (old_v < 0 && nv > 0)) {
                    nv = 0;
                }
                v[i] = nv;
            }
            s[i] += v[i] >> 2;
            if (s[i] < 0) s[i] += 8192;
            if (s[i] >= 8192) s[i] -= 8192;
        }
    }

    int digest = 216613626;
    for (int i = 0; i < n; i++) {
        digest = (digest ^ (s[i] + v[i] * 7)) * 16777619;
    }
    return digest ^ (stick_cnt * 31 + slip_cnt * 13);
}
