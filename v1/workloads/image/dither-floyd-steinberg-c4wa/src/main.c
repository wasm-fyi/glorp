int quantize4(int v) {
    if (v < 43) return 0;
    if (v < 128) return 85;
    if (v < 213) return 170;
    return 255;
}

extern int benchmark() {
    int *buf = (int *)1024;
    char *out = (char *)20480;
    int w = 64;
    int h = 64;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int dx = x - 32;
            int dy = y - 32;
            int rad = (dx * dx + dy * dy) / 8;
            int val = (x * 2 + y * 2 + rad) & 255;
            buf[y * w + x] = val * 16;
        }
    }

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int idx = y * w + x;
            int old_v = buf[idx] / 16;
            if (old_v < 0) old_v = 0;
            if (old_v > 255) old_v = 255;
            int q = quantize4(old_v);
            out[idx] = (char)q;
            int err = buf[idx] - q * 16;

            if (x + 1 < w) {
                buf[idx + 1] += (err * 7) / 16;
            }
            if (y + 1 < h) {
                int next_row = idx + w;
                if (x > 0) buf[next_row - 1] += (err * 3) / 16;
                buf[next_row] += (err * 5) / 16;
                if (x + 1 < w) buf[next_row + 1] += err / 16;
            }
        }
    }

    int hash = 216613626;
    for (int i = 0; i < w * h; i++) {
        hash = (hash ^ ((int)out[i] & 255)) * 16777619;
    }
    return hash;
}
