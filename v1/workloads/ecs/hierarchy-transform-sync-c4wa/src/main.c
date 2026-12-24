extern int benchmark() {
    int *parent = (int *)1024;
    int *lx = (int *)2048;
    int *ly = (int *)3072;
    int *lrot = (int *)4096;
    int *lsc = (int *)5120;
    int *wx = (int *)6144;
    int *wy = (int *)7168;
    int *wrot = (int *)8192;
    int *wsc = (int *)9216;
    int n = 256;
    int i;
    int frame;
    int p;
    int sx;
    int sy;
    int rx;
    int ry;
    int pr;
    int rng = 358979323;
    int checksum = 360555127;

    parent[0] = -1;
    for (i = 1; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        parent[i] = ((rng >> 16) & 65535) % i;
    }
    for (i = 0; i < n; i = i + 1) {
        rng = rng * 1664525 + 1013904223;
        lx[i] = ((rng >> 18) & 127) - 64;
        ly[i] = ((rng >> 10) & 127) - 64;
        lrot[i] = (rng >> 8) & 3;
        lsc[i] = 220 + ((rng >> 4) & 63);
    }

    for (frame = 0; frame < 16; frame = frame + 1) {
        for (i = 0; i < n; i = i + 1) {
            if ((i & 7) == (frame & 7)) {
                lx[i] = lx[i] + 3;
                lrot[i] = (lrot[i] + 1) & 3;
            }
            p = parent[i];
            if (p < 0) {
                wx[i] = lx[i];
                wy[i] = ly[i];
                wrot[i] = lrot[i];
                wsc[i] = lsc[i];
            } else {
                sx = (lx[i] * wsc[p]) >> 8;
                sy = (ly[i] * wsc[p]) >> 8;
                pr = wrot[p];
                if (pr == 0) {
                    rx = sx;
                    ry = sy;
                } else if (pr == 1) {
                    rx = -sy;
                    ry = sx;
                } else if (pr == 2) {
                    rx = -sx;
                    ry = -sy;
                } else {
                    rx = sy;
                    ry = -sx;
                }
                wx[i] = wx[p] + rx;
                wy[i] = wy[p] + ry;
                wrot[i] = (pr + lrot[i]) & 3;
                wsc[i] = (wsc[p] * lsc[i]) >> 8;
            }
        }
    }

    for (i = 0; i < n; i = i + 1) {
        checksum = (checksum * 16777619) ^ (wx[i] * 31 + wy[i] * 7 + wrot[i] * 3 + wsc[i]);
    }
    return checksum;
}
