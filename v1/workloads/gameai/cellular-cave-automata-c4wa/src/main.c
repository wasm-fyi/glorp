extern int benchmark() {
    int *m0 = (int *)1024;
    int *m1 = (int *)6144;
    int *vis = (int *)11264;
    int *q = (int *)16384;
    int n = 32;
    int x;
    int y;
    int pass;

    int seed = 192837;
    for (y = 0; y < n; y = y + 1) {
        for (x = 0; x < n; x = x + 1) {
            if (x == 0 || y == 0 || x == n - 1 || y == n - 1) {
                m0[y * n + x] = 1;
            } else {
                seed = (seed * 1103515245 + 12345) & 2147483647;
                int w = 0;
                if (((seed >> 16) & 100) < 46) {
                    w = 1;
                }
                m0[y * n + x] = w;
            }
        }
    }

    for (pass = 0; pass < 5; pass = pass + 1) {
        for (y = 0; y < n; y = y + 1) {
            for (x = 0; x < n; x = x + 1) {
                if (x == 0 || y == 0 || x == n - 1 || y == n - 1) {
                    m1[y * n + x] = 1;
                } else {
                    int cnt = 0;
                    int dy;
                    int dx;
                    for (dy = -1; dy <= 1; dy = dy + 1) {
                        for (dx = -1; dx <= 1; dx = dx + 1) {
                            if (dx != 0 || dy != 0) {
                                cnt = cnt + m0[(y + dy) * n + (x + dx)];
                            }
                        }
                    }
                    int cur = m0[y * n + x];
                    if (cur != 0) {
                        if (cnt >= 4) { m1[y * n + x] = 1; } else { m1[y * n + x] = 0; }
                    } else {
                        if (cnt >= 5) { m1[y * n + x] = 1; } else { m1[y * n + x] = 0; }
                    }
                }
            }
        }
        int *tmp = m0;
        m0 = m1;
        m1 = tmp;
    }

    int i;
    for (i = 0; i < n * n; i = i + 1) {
        vis[i] = 0;
    }

    int rooms = 0;
    int max_room = 0;
    int total_open = 0;
    for (i = 0; i < n * n; i = i + 1) {
        if (m0[i] == 0 && vis[i] == 0) {
            rooms = rooms + 1;
            int head = 0;
            int tail = 0;
            q[tail] = i;
            tail = tail + 1;
            vis[i] = 1;
            int sz = 0;
            for (; head < tail; ) {
                int c = q[head];
                head = head + 1;
                sz = sz + 1;
                int cx = c % n;
                int cy = c / n;
                int d;
                for (d = 0; d < 4; d = d + 1) {
                    int nx = cx;
                    int ny = cy;
                    if (d == 0) { nx = cx + 1; }
                    else if (d == 1) { nx = cx - 1; }
                    else if (d == 2) { ny = cy + 1; }
                    else { ny = cy - 1; }
                    int ni = ny * n + nx;
                    if (m0[ni] == 0 && vis[ni] == 0) {
                        vis[ni] = 1;
                        q[tail] = ni;
                        tail = tail + 1;
                    }
                }
            }
            total_open = total_open + sz;
            if (sz > max_room) {
                max_room = sz;
            }
        }
    }

    int acc = (rooms * 1009) ^ (max_room * 37) ^ total_open;
    for (i = 0; i < n * n; i = i + 1) {
        if (m0[i] == 0) {
            acc = (acc + i * 7) & 2147483647;
        }
    }
    return acc;
}
