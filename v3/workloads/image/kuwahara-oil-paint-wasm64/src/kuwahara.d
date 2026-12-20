module kuwahara;

import integral;

extern(C) @nogc nothrow:

// Applies anisotropic 4-quadrant Kuwahara oil-painting filter using O(1) integral image variance.
void kuwahara_filter(const ubyte* src, ubyte* dst, IntegralPlanes* sat, int w, int h, int radius) {
    build_integral_planes(src, w, h, sat);

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            QuadrantStats best = query_quadrant(sat, w, h, x - radius, y - radius, x, y);
            QuadrantStats ne = query_quadrant(sat, w, h, x, y - radius, x + radius, y);
            QuadrantStats sw = query_quadrant(sat, w, h, x - radius, y, x, y + radius);
            QuadrantStats se = query_quadrant(sat, w, h, x, y, x + radius, y + radius);

            if (ne.var_num * best.n * best.n < best.var_num * ne.n * ne.n) {
                best = ne;
            }
            if (sw.var_num * best.n * best.n < best.var_num * sw.n * sw.n) {
                best = sw;
            }
            if (se.var_num * best.n * best.n < best.var_num * se.n * se.n) {
                best = se;
            }

            int off = (y * w + x) * 3;
            dst[off] = best.r;
            dst[off + 1] = best.g;
            dst[off + 2] = best.b;
        }
    }
}
