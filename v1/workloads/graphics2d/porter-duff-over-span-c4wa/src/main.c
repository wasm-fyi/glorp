int blend_over(int src, int dst) {
    int sa = (src >> 24) & 255;
    int sr = (src >> 16) & 255;
    int sg = (src >> 8) & 255;
    int sb = src & 255;

    int da = (dst >> 24) & 255;
    int dr = (dst >> 16) & 255;
    int dg = (dst >> 8) & 255;
    int db = dst & 255;

    int inv_a = 255 - sa;
    int oa = sa + ((da * inv_a + 127) >> 8);
    int or_ = sr + ((dr * inv_a + 127) >> 8);
    int og = sg + ((dg * inv_a + 127) >> 8);
    int ob = sb + ((db * inv_a + 127) >> 8);

    if (oa > 255) { oa = 255; }
    if (or_ > 255) { or_ = 255; }
    if (og > 255) { og = 255; }
    if (ob > 255) { ob = 255; }

    return (oa << 24) | (or_ << 16) | (og << 8) | ob;
}

extern int benchmark() {
    int *dst = (int *)1024;
    int n = 512;
    int i;
    int span;

    for (i = 0; i < n; i = i + 1) {
        int a = 255;
        int r = (i * 3) & 255;
        int g = (i * 5 + 40) & 255;
        int b = (i * 7 + 80) & 255;
        dst[i] = (a << 24) | (r << 16) | (g << 8) | b;
    }

    for (span = 0; span < 24; span = span + 1) {
        int start = (span * 37) & 255;
        int len = 96 + (span * 19) % 160;
        int sa = 64 + ((span * 29) & 127);
        for (i = 0; i < len; i = i + 1) {
            int pos = start + i;
            if (pos >= n) { break; }
            int sr = (((span * 43 + i * 3) & 255) * sa) >> 8;
            int sg = (((span * 67 + i * 5) & 255) * sa) >> 8;
            int sb = (((span * 97 + i * 7) & 255) * sa) >> 8;
            int src = (sa << 24) | (sr << 16) | (sg << 8) | sb;
            dst[pos] = blend_over(src, dst[pos]);
        }
    }

    int acc = 0;
    for (i = 0; i < n; i = i + 1) {
        acc = (acc * 31 + (dst[i] & 65535) + ((dst[i] >> 16) & 65535)) & 2147483647;
    }
    return acc;
}
