int popcnt16(int x) {
    int c = 0;
    int v = x & 65535;
    for (; v != 0; ) {
        c = c + (v & 1);
        v = v >> 1;
    }
    return c;
}

extern int benchmark() {
    int *state = (int *)1024;
    int *err_win = (int *)2048;
    int *cooldown = (int *)3072;
    int *half_ok = (int *)4096;
    int *trips = (int *)5120;
    int n = 32;
    int i;

    for (i = 0; i < n; i = i + 1) {
        state[i] = 0;
        err_win[i] = 0;
        cooldown[i] = 0;
        half_ok[i] = 0;
        trips[i] = 0;
    }

    int seed = 98765;
    int served = 0;
    int short_circ = 0;
    int acc = 0;

    for (i = 0; i < 1200; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int u = (seed >> 16) & 31;
        int burst = ((i >> 6) & 3) == (u & 3);
        int fail_prob = 3;
        if (burst != 0) {
            fail_prob = 11;
        }
        int is_err = ((seed >> 8) & 15) < fail_prob;

        if (state[u] == 1) {
            cooldown[u] = cooldown[u] - 1;
            if (cooldown[u] <= 0) {
                state[u] = 2;
                half_ok[u] = 0;
            } else {
                short_circ = short_circ + 1;
            }
        }

        if (state[u] == 0) {
            served = served + 1;
            err_win[u] = ((err_win[u] << 1) | is_err) & 65535;
            if (popcnt16(err_win[u]) >= 7) {
                state[u] = 1;
                cooldown[u] = 6 + (u & 7);
                trips[u] = trips[u] + 1;
            }
        } else if (state[u] == 2) {
            served = served + 1;
            if (is_err != 0) {
                state[u] = 1;
                cooldown[u] = 8 + (u & 7);
                trips[u] = trips[u] + 1;
            } else {
                half_ok[u] = half_ok[u] + 1;
                if (half_ok[u] >= 3) {
                    state[u] = 0;
                    err_win[u] = 0;
                }
            }
        }
        acc = (acc * 17 + state[u] + u) & 2147483647;
    }

    for (i = 0; i < n; i = i + 1) {
        acc = acc ^ (trips[i] * (i + 5)) ^ (state[i] << (i & 7));
    }
    return acc ^ (served * 31) ^ (short_circ * 13);
}
