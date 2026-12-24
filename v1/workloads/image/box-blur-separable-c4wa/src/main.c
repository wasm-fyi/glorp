extern int benchmark() {
    char *img = (char *)1024;
    char *tmp = (char *)6144;
    char *out = (char *)11264;
    int w = 64;
    int h = 64;
    int seed = 135792468;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            seed = seed * 1664525 + 1013904223;
            int v = ((x * 3 + y * 5) & 255) ^ ((seed >> 20) & 31);
            img[y * w + x] = (char)(v & 255);
        }
    }

    for (int pass = 0; pass < 3; pass++) {
        for (int y = 0; y < h; y++) {
            int row = y * w;
            int sum = ((int)img[row] & 255) * 3
                    + ((int)img[row + 1] & 255)
                    + ((int)img[row + 2] & 255);
            for (int x = 0; x < w; x++) {
                tmp[row + x] = (char)(sum / 5);
                int lx = x - 2;
                if (lx < 0) lx = 0;
                int rx = x + 3;
                if (rx >= w) rx = w - 1;
                sum += ((int)img[row + rx] & 255) - ((int)img[row + lx] & 255);
            }
        }

        for (int x = 0; x < w; x++) {
            int sum = ((int)tmp[x] & 255) * 3
                    + ((int)tmp[w + x] & 255)
                    + ((int)tmp[2 * w + x] & 255);
            for (int y = 0; y < h; y++) {
                out[y * w + x] = (char)(sum / 5);
                int ty = y - 2;
                if (ty < 0) ty = 0;
                int by = y + 3;
                if (by >= h) by = h - 1;
                sum += ((int)tmp[by * w + x] & 255) - ((int)tmp[ty * w + x] & 255);
            }
        }

        for (int i = 0; i < w * h; i++) {
            img[i] = out[i];
        }
    }

    int hash = 216613626;
    for (int i = 0; i < w * h; i++) {
        hash = (hash ^ ((int)out[i] & 255)) * 16777619;
    }
    return hash;
}
