int iabs(int x) {
    if (x < 0) {
        return -x;
    }
    return x;
}

extern int benchmark() {
    int *grid = (int *)1024;
    int *gscore = (int *)4096;
    int *fscore = (int *)7168;
    int *closed = (int *)10240;
    int *heap = (int *)13312;
    int w = 24;
    int n = w * w;
    int i;
    int q;

    for (i = 0; i < n; i = i + 1) {
        int x = i % w;
        int y = i / w;
        int wall = 0;
        if (((x * 17 + y * 31 + x * y) & 15) < 4) {
            wall = 1;
        }
        if (x == 1 || x == w - 2 || y == 1 || y == w - 2 || x == 12 || y == 12) {
            wall = 0;
        }
        grid[i] = wall;
    }

    int acc = 0;
    for (q = 0; q < 6; q = q + 1) {
        int sx = 1 + (q & 1) * 11;
        int sy = 1 + (q >> 1) * 5;
        int gx = w - 2 - (q & 2) * 3;
        int gy = w - 2 - (q & 1) * 6;
        int start = sy * w + sx;
        int goal = gy * w + gx;
        grid[start] = 0;
        grid[goal] = 0;

        for (i = 0; i < n; i = i + 1) {
            gscore[i] = 999999;
            fscore[i] = 999999;
            closed[i] = 0;
        }

        gscore[start] = 0;
        fscore[start] = iabs(gx - sx) + iabs(gy - sy);
        int hsz = 0;
        heap[hsz] = start;
        hsz = hsz + 1;

        int expanded = 0;
        int found = 0;
        for (; hsz > 0; ) {
            int cur = heap[0];
            hsz = hsz - 1;
            heap[0] = heap[hsz];
            int pos = 0;
            for (; 1; ) {
                int l = pos * 2 + 1;
                int r = pos * 2 + 2;
                int sm = pos;
                if (l < hsz && fscore[heap[l]] < fscore[heap[sm]]) { sm = l; }
                if (r < hsz && fscore[heap[r]] < fscore[heap[sm]]) { sm = r; }
                if (sm == pos) { break; }
                int tmp = heap[pos];
                heap[pos] = heap[sm];
                heap[sm] = tmp;
                pos = sm;
            }

            if (closed[cur] != 0) {
                continue;
            }
            closed[cur] = 1;
            expanded = expanded + 1;
            if (cur == goal) {
                found = gscore[cur];
                break;
            }

            int cx = cur % w;
            int cy = cur / w;
            int d;
            for (d = 0; d < 4; d = d + 1) {
                int nx = cx;
                int ny = cy;
                if (d == 0) { nx = cx + 1; }
                else if (d == 1) { nx = cx - 1; }
                else if (d == 2) { ny = cy + 1; }
                else { ny = cy - 1; }
                if (nx >= 0 && nx < w && ny >= 0 && ny < w) {
                    int ni = ny * w + nx;
                    if (grid[ni] == 0 && closed[ni] == 0) {
                        int ng = gscore[cur] + 1;
                        if (ng < gscore[ni]) {
                            gscore[ni] = ng;
                            fscore[ni] = ng + iabs(gx - nx) + iabs(gy - ny);
                            int p = hsz;
                            heap[p] = ni;
                            hsz = hsz + 1;
                            for (; p > 0; ) {
                                int par = (p - 1) >> 1;
                                if (fscore[heap[p]] < fscore[heap[par]]) {
                                    int t = heap[p];
                                    heap[p] = heap[par];
                                    heap[par] = t;
                                    p = par;
                                } else {
                                    break;
                                }
                            }
                        }
                    }
                }
            }
        }
        acc = (acc * 31 + found * 17 + expanded) & 2147483647;
    }

    return acc;
}
