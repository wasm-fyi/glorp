module integral;

extern(C) @nogc nothrow:

enum int MAX_IMG_W = 96;
enum int MAX_IMG_H = 96;
enum int SAT_W = MAX_IMG_W + 1;
enum int SAT_H = MAX_IMG_H + 1;

struct IntegralPlanes {
    uint[SAT_W * SAT_H * 3] sum;
    ulong[SAT_W * SAT_H * 3] sum_sq;
}

struct QuadrantStats {
    ulong var_num; // sum_{c=0..2} (N * Q_c - S_c^2)
    ulong n;
    ubyte r;
    ubyte g;
    ubyte b;
}

void build_integral_planes(const ubyte* rgb, int w, int h, IntegralPlanes* sat) {
    int sw = w + 1;
    // Clear top row (y = 0)
    for (int x = 0; x <= w; x++) {
        int off = x * 3;
        sat.sum[off] = 0;
        sat.sum[off + 1] = 0;
        sat.sum[off + 2] = 0;
        sat.sum_sq[off] = 0;
        sat.sum_sq[off + 1] = 0;
        sat.sum_sq[off + 2] = 0;
    }

    for (int y = 0; y < h; y++) {
        uint row_s0 = 0, row_s1 = 0, row_s2 = 0;
        ulong row_q0 = 0, row_q1 = 0, row_q2 = 0;

        int dst_left = ((y + 1) * sw) * 3;
        sat.sum[dst_left] = 0;
        sat.sum[dst_left + 1] = 0;
        sat.sum[dst_left + 2] = 0;
        sat.sum_sq[dst_left] = 0;
        sat.sum_sq[dst_left + 1] = 0;
        sat.sum_sq[dst_left + 2] = 0;

        for (int x = 0; x < w; x++) {
            int p = (y * w + x) * 3;
            uint r = rgb[p];
            uint g = rgb[p + 1];
            uint b = rgb[p + 2];

            row_s0 += r;
            row_s1 += g;
            row_s2 += b;
            row_q0 += cast(ulong)r * r;
            row_q1 += cast(ulong)g * g;
            row_q2 += cast(ulong)b * b;

            int cur = ((y + 1) * sw + (x + 1)) * 3;
            int above = (y * sw + (x + 1)) * 3;
            sat.sum[cur] = sat.sum[above] + row_s0;
            sat.sum[cur + 1] = sat.sum[above + 1] + row_s1;
            sat.sum[cur + 2] = sat.sum[above + 2] + row_s2;

            sat.sum_sq[cur] = sat.sum_sq[above] + row_q0;
            sat.sum_sq[cur + 1] = sat.sum_sq[above + 1] + row_q1;
            sat.sum_sq[cur + 2] = sat.sum_sq[above + 2] + row_q2;
        }
    }
}

QuadrantStats query_quadrant(const IntegralPlanes* sat, int w, int h, int x0, int y0, int x1, int y1) {
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 >= w) x1 = w - 1;
    if (y1 >= h) y1 = h - 1;

    int sw = w + 1;
    ulong n = cast(ulong)(x1 - x0 + 1) * cast(ulong)(y1 - y0 + 1);

    int br = ((y1 + 1) * sw + (x1 + 1)) * 3;
    int bl = ((y1 + 1) * sw + x0) * 3;
    int tr = (y0 * sw + (x1 + 1)) * 3;
    int tl = (y0 * sw + x0) * 3;

    QuadrantStats qs;
    qs.n = n;

    ulong s0 = cast(ulong)sat.sum[br] - sat.sum[bl] - sat.sum[tr] + sat.sum[tl];
    ulong s1 = cast(ulong)sat.sum[br + 1] - sat.sum[bl + 1] - sat.sum[tr + 1] + sat.sum[tl + 1];
    ulong s2 = cast(ulong)sat.sum[br + 2] - sat.sum[bl + 2] - sat.sum[tr + 2] + sat.sum[tl + 2];

    ulong q0 = sat.sum_sq[br] - sat.sum_sq[bl] - sat.sum_sq[tr] + sat.sum_sq[tl];
    ulong q1 = sat.sum_sq[br + 1] - sat.sum_sq[bl + 1] - sat.sum_sq[tr + 1] + sat.sum_sq[tl + 1];
    ulong q2 = sat.sum_sq[br + 2] - sat.sum_sq[bl + 2] - sat.sum_sq[tr + 2] + sat.sum_sq[tl + 2];

    qs.var_num = (n * q0 - s0 * s0) + (n * q1 - s1 * s1) + (n * q2 - s2 * s2);
    ulong half = n >> 1;
    qs.r = cast(ubyte)((s0 + half) / n);
    qs.g = cast(ubyte)((s1 + half) / n);
    qs.b = cast(ubyte)((s2 + half) / n);
    return qs;
}
