int rect_sum(int *sat, int stride, int x0, int y0, int x1, int y1) {
    return sat[y1 * stride + x1] - sat[y0 * stride + x1]
         - sat[y1 * stride + x0] + sat[y0 * stride + x0];
}

extern int benchmark() {
    char *img = (char *)1024;
    int *sat = (int *)8192;
    int w = 64;
    int h = 64;
    int stride = 65;
    int seed = 77113355;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            seed = seed * 1664525 + 1013904223;
            int v = ((x * 5 ^ y * 3) + ((seed >> 20) & 31)) & 255;
            img[y * w + x] = (char)v;
        }
    }

    for (int i = 0; i < stride; i++) {
        sat[i] = 0;
        sat[i * stride] = 0;
    }

    for (int y = 1; y <= h; y++) {
        int row_sum = 0;
        for (int x = 1; x <= w; x++) {
            row_sum += (int)img[(y - 1) * w + (x - 1)] & 255;
            sat[y * stride + x] = sat[(y - 1) * stride + x] + row_sum;
        }
    }

    int acc = 17;
    for (int scale = 4; scale <= 12; scale += 4) {
        int half = scale / 2;
        for (int y = 0; y + scale <= h; y += 2) {
            for (int x = 0; x + scale <= w; x += 2) {
                int left = rect_sum(sat, stride, x, y, x + half, y + scale);
                int right = rect_sum(sat, stride, x + half, y, x + scale, y + scale);
                int top = rect_sum(sat, stride, x, y, x + scale, y + half);
                int bot = rect_sum(sat, stride, x, y + half, x + scale, y + scale);
                int h_resp = left - right;
                int v_resp = top - bot;
                int score = (h_resp > 0 ? h_resp : -h_resp) + (v_resp > 0 ? v_resp : -v_resp);
                acc = acc * 31 + score;
            }
        }
    }

    return acc;
}
