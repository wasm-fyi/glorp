extern int benchmark() {
    int *c0 = (int *)1024;
    int *c1 = (int *)6144;
    int n = 32;
    int x;
    int y;
    int step;

    for (y = 0; y < n; y = y + 1) {
        for (x = 0; x < n; x = x + 1) {
            int dx = x - 10;
            int dy = y - 16;
            int r2 = dx * dx + dy * dy;
            int v = 0;
            if (r2 < 25) {
                v = (25 - r2) * 128;
            }
            c0[y * n + x] = v;
            c1[y * n + x] = v;
        }
    }

    for (step = 0; step < 32; step = step + 1) {
        for (y = 1; y < n - 1; y = y + 1) {
            for (x = 1; x < n - 1; x = x + 1) {
                int idx = y * n + x;
                int ux = 16 - (y - 16);
                int uy = (x - 16) + 8;
                int cur = c0[idx];
                int dcx = 0;
                int dcy = 0;

                if (ux >= 0) {
                    dcx = ux * (cur - c0[idx - 1]);
                } else {
                    dcx = ux * (c0[idx + 1] - cur);
                }
                if (uy >= 0) {
                    dcy = uy * (cur - c0[idx - n]);
                } else {
                    dcy = uy * (c0[idx + n] - cur);
                }

                int nxt = cur - ((dcx + dcy) >> 7);
                if (nxt < 0) {
                    nxt = 0;
                }
                c1[idx] = nxt;
            }
        }
        int *tmp = c0;
        c0 = c1;
        c1 = tmp;
    }

    int acc = 0;
    for (y = 0; y < n; y = y + 1) {
        for (x = 0; x < n; x = x + 1) {
            acc = (acc * 31 + c0[y * n + x]) & 2147483647;
        }
    }
    return acc;
}
