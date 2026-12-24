extern int benchmark() {
    int *g0 = (int *)1024;
    int *g1 = (int *)6144;
    int n = 32;
    int x;
    int y;
    int it;

    for (y = 0; y < n; y = y + 1) {
        for (x = 0; x < n; x = x + 1) {
            int val = 100;
            if (y == 0 || x == 0) {
                val = 4096;
            } else if (y == n - 1 || x == n - 1) {
                val = 256;
            }
            g0[y * n + x] = val;
            g1[y * n + x] = val;
        }
    }

    for (it = 0; it < 36; it = it + 1) {
        for (y = 1; y < n - 1; y = y + 1) {
            int row = y * n;
            for (x = 1; x < n - 1; x = x + 1) {
                int idx = row + x;
                int sum = g0[idx - 1] + g0[idx + 1] + g0[idx - n] + g0[idx + n];
                int nxt = (sum + g0[idx] * 4) >> 3;
                if (x == 16 && y == 16) {
                    nxt = 4096;
                }
                g1[idx] = nxt;
            }
        }
        int *tmp = g0;
        g0 = g1;
        g1 = tmp;
    }

    int acc = 0;
    for (y = 1; y < n - 1; y = y + 1) {
        for (x = 1; x < n - 1; x = x + 1) {
            acc = (acc * 31 + g0[y * n + x]) & 2147483647;
        }
    }
    return acc;
}
