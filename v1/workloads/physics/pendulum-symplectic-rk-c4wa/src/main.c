void compute_acc(int *pos, int *vel, int *acc, int n) {
    for (int i = 0; i < n; i++) {
        int left = (i > 0) ? pos[i - 1] : 0;
        int right = (i + 1 < n) ? pos[i + 1] : 0;
        int lap = left - 2 * pos[i] + right;
        int force = -((pos[i] * 96) >> 8) + ((lap * 144) >> 8) - ((vel[i] * 12) >> 8);
        acc[i] = force;
    }
}

extern int benchmark() {
    int *pos = (int *)1024;
    int *vel = (int *)2048;
    int *acc = (int *)3072;
    int *acc_new = (int *)4096;
    int n = 32;
    int dt = 64;

    for (int i = 0; i < n; i++) {
        pos[i] = ((i - 16) * 180) ^ ((i & 3) * 90);
        vel[i] = ((i & 1) ? 120 : -120) + i * 7;
        acc[i] = 0;
        acc_new[i] = 0;
    }

    compute_acc(pos, vel, acc, n);

    for (int step = 0; step < 220; step++) {
        for (int i = 0; i < n; i++) {
            int dx = (vel[i] * dt) >> 8;
            int ddx = (((acc[i] * dt) >> 8) * dt) >> 9;
            pos[i] = pos[i] + dx + ddx;
        }
        compute_acc(pos, vel, acc_new, n);
        for (int i = 0; i < n; i++) {
            vel[i] = vel[i] + (((acc[i] + acc_new[i]) * dt) >> 9);
            acc[i] = acc_new[i];
        }
    }

    int digest = 216613626;
    for (int i = 0; i < n; i++) {
        digest = (digest ^ (pos[i] + vel[i] * 3)) * 16777619;
    }
    return digest;
}
