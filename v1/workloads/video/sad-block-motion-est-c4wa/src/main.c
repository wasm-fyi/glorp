int iabs(int v) {
    return v < 0 ? -v : v;
}

extern int benchmark() {
    char *ref = (char *)1024;
    char *cur = (char *)8192;
    int w = 48;
    int h = 48;
    int x;
    int y;
    int bx;
    int by;
    int acc = -2128831035;

    for (y = 0; y < h; y++) {
        for (x = 0; x < w; x++) {
            int p = ((x * 7 + y * 11 + ((x * y) >> 3)) & 255);
            ref[y * w + x] = (char)p;
        }
    }
    for (y = 0; y < h; y++) {
        for (x = 0; x < w; x++) {
            int sx = x + 3;
            int sy = y - 2;
            if (sx >= w) sx = w - 1;
            if (sy < 0) sy = 0;
            cur[y * w + x] = (char)(((ref[sy * w + sx] & 255) + ((x ^ y) & 7)) & 255);
        }
    }

    for (by = 8; by <= h - 16; by += 8) {
        for (bx = 8; bx <= w - 16; bx += 8) {
            int best_sad = 100000000;
            int best_dx = 0;
            int best_dy = 0;
            int dy;
            int dx;

            for (dy = -7; dy <= 7; dy++) {
                for (dx = -7; dx <= 7; dx++) {
                    int sad = 0;
                    int r;
                    int c;
                    for (r = 0; r < 8; r++) {
                        int crow = (by + r) * w + bx;
                        int rrow = (by + dy + r) * w + (bx + dx);
                        for (c = 0; c < 8; c++) {
                            sad += iabs((cur[crow + c] & 255) - (ref[rrow + c] & 255));
                        }
                    }
                    if (sad < best_sad) {
                        best_sad = sad;
                        best_dx = dx;
                        best_dy = dy;
                    }
                }
            }
            acc = (acc ^ (best_sad * 17 + (best_dx + 8) * 31 + (best_dy + 8))) * 16777619;
        }
    }
    return acc;
}
