int tri_cross(int ax, int ay, int bx, int by, int cx, int cy) {
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

int pt_in_tri(int px, int py, int ax, int ay, int bx, int by, int cx, int cy) {
    int c1 = tri_cross(ax, ay, bx, by, px, py);
    int c2 = tri_cross(bx, by, cx, cy, px, py);
    int c3 = tri_cross(cx, cy, ax, ay, px, py);
    if (c1 >= 0 && c2 >= 0 && c3 >= 0) {
        return 1;
    }
    return 0;
}

extern int benchmark() {
    int *vx = (int *)1024;
    int *vy = (int *)2048;
    int *nxt = (int *)3072;
    int *prv = (int *)4096;
    int poly;
    int i;
    int acc = 0;

    for (poly = 0; poly < 16; poly = poly + 1) {
        int n = 20;
        for (i = 0; i < n; i = i + 1) {
            int rad = 140 + ((i & 1) * 45) + ((poly * 13 + i * 7) & 31);
            int q = i / 5;
            int t = (i % 5) * 24;
            int dx = 0;
            int dy = 0;
            if (q == 0) { dx = 120 - t; dy = t; }
            else if (q == 1) { dx = -t; dy = 120 - t; }
            else if (q == 2) { dx = t - 120; dy = -t; }
            else { dx = t; dy = t - 120; }
            vx[i] = 256 + ((rad * dx) >> 7);
            vy[i] = 256 + ((rad * dy) >> 7);
            nxt[i] = (i + 1) % n;
            prv[i] = (i + n - 1) % n;
        }

        int rem = n;
        int cur = 0;
        int guard = 0;
        int area_sum = 0;
        for (; rem > 3 && guard < 200; ) {
            guard = guard + 1;
            int p = prv[cur];
            int nx = nxt[cur];
            int area = tri_cross(vx[p], vy[p], vx[cur], vy[cur], vx[nx], vy[nx]);
            int is_ear = 0;
            if (area > 0) {
                is_ear = 1;
                int k = nxt[nx];
                for (; k != p; ) {
                    if (pt_in_tri(vx[k], vy[k], vx[p], vy[p], vx[cur], vy[cur], vx[nx], vy[nx]) != 0) {
                        is_ear = 0;
                        break;
                    }
                    k = nxt[k];
                }
            }
            if (is_ear != 0) {
                area_sum = area_sum + area;
                nxt[p] = nx;
                prv[nx] = p;
                rem = rem - 1;
                cur = nx;
            } else {
                cur = nx;
            }
        }
        int p0 = prv[cur];
        int p2 = nxt[cur];
        area_sum = area_sum + tri_cross(vx[p0], vy[p0], vx[cur], vy[cur], vx[p2], vy[p2]);
        acc = (acc * 31 + area_sum + rem) & 2147483647;
    }

    return acc;
}
