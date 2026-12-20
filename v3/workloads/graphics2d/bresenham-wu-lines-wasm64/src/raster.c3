module raster;

import fb;

fn int iabs(int v) @inline {
    return v < 0 ? -v : v;
}

// Liang-Barsky fixed-point / float clipping to [0, FB_W-1] x [0, FB_H-1]
fn bool clip_line_f64(double* x0, double* y0, double* x1, double* y1, double max_x, double max_y) {
    double dx = *x1 - *x0;
    double dy = *y1 - *y0;
    double t0 = 0.0;
    double t1 = 1.0;

    double[4] p = { -dx, dx, -dy, dy };
    double[4] q = { *x0, max_x - *x0, *y0, max_y - *y0 };

    for (int i = 0; i < 4; i++) {
        if (p[i] == 0.0) {
            if (q[i] < 0.0) return false;
        } else {
            double t = q[i] / p[i];
            if (p[i] < 0.0) {
                if (t > t1) return false;
                if (t > t0) t0 = t;
            } else {
                if (t < t0) return false;
                if (t < t1) t1 = t;
            }
        }
    }

    double nx0 = *x0 + t0 * dx;
    double ny0 = *y0 + t0 * dy;
    double nx1 = *x0 + t1 * dx;
    double ny1 = *y0 + t1 * dy;
    *x0 = nx0;
    *y0 = ny0;
    *x1 = nx1;
    *y1 = ny1;
    return true;
}

// Classic 8-octant Bresenham integer line rasterizer; returns pixel count plotted
fn uint draw_bresenham(Framebuffer* f, int x0, int y0, int x1, int y1, uint color_rgba) {
    double fx0 = (double)x0;
    double fy0 = (double)y0;
    double fx1 = (double)x1;
    double fy1 = (double)y1;
    if (!clip_line_f64(&fx0, &fy0, &fx1, &fy1, (double)(fb::FB_W - 1), (double)(fb::FB_H - 1))) {
        return 0;
    }

    int ix0 = (int)(fx0 + 0.5);
    int iy0 = (int)(fy0 + 0.5);
    int ix1 = (int)(fx1 + 0.5);
    int iy1 = (int)(fy1 + 0.5);

    int dx = iabs(ix1 - ix0);
    int sx = ix0 < ix1 ? 1 : -1;
    int dy = -iabs(iy1 - iy0);
    int sy = iy0 < iy1 ? 1 : -1;
    int err = dx + dy;
    uint count = 0;

    while (true) {
        f.plot_solid(ix0, iy0, color_rgba);
        count++;
        if (ix0 == ix1 && iy0 == iy1) break;
        int e2 = 2 * err;
        if (e2 >= dy) {
            err += dy;
            ix0 += sx;
        }
        if (e2 <= dx) {
            err += dx;
            iy0 += sy;
        }
    }
    return count;
}

fn int floor_to_int(double x) @inline {
    int i = (int)x;
    return (double)i > x ? i - 1 : i;
}

fn int round_to_int(double x) @inline {
    return floor_to_int(x + 0.5);
}

fn double fpart(double x) @inline {
    return x - (double)floor_to_int(x);
}

fn double rfpart(double x) @inline {
    return 1.0 - fpart(x);
}

fn uint to_q16(double v) @inline {
    if (v <= 0.0) return 0;
    if (v >= 1.0) return 65536;
    return (uint)(v * 65536.0 + 0.5);
}

// Xiaolin Wu anti-aliased sub-pixel line rasterizer with Q16 fractional coverage & endpoint weighting
fn ulong draw_xiaolin_wu(Framebuffer* f, double x0, double y0, double x1, double y1, uint color_rgba) {
    if (!clip_line_f64(&x0, &y0, &x1, &y1, (double)(fb::FB_W - 1), (double)(fb::FB_H - 1))) {
        return 0;
    }

    double dx = x1 - x0;
    double dy = y1 - y0;
    double adx = dx < 0.0 ? -dx : dx;
    double ady = dy < 0.0 ? -dy : dy;
    bool steep = ady > adx;

    if (steep) {
        double tmp = x0; x0 = y0; y0 = tmp;
        tmp = x1; x1 = y1; y1 = tmp;
    }
    if (x0 > x1) {
        double tmp = x0; x0 = x1; x1 = tmp;
        tmp = y0; y0 = y1; y1 = tmp;
    }

    dx = x1 - x0;
    dy = y1 - y0;
    double gradient = (dx < 1e-12 && dx > -1e-12) ? 1.0 : (dy / dx);

    ulong total_cov_q16 = 0;

    // First endpoint
    int xend = round_to_int(x0);
    double yend = y0 + gradient * ((double)xend - x0);
    double xgap = rfpart(x0 + 0.5);
    int xpxl1 = xend;
    int ypxl1 = floor_to_int(yend);

    uint c1a = to_q16(rfpart(yend) * xgap);
    uint c1b = to_q16(fpart(yend) * xgap);
    total_cov_q16 += (ulong)c1a + (ulong)c1b;
    if (steep) {
        f.blend_aa_q16(ypxl1, xpxl1, color_rgba, c1a);
        f.blend_aa_q16(ypxl1 + 1, xpxl1, color_rgba, c1b);
    } else {
        f.blend_aa_q16(xpxl1, ypxl1, color_rgba, c1a);
        f.blend_aa_q16(xpxl1, ypxl1 + 1, color_rgba, c1b);
    }

    // Fixed-point 16.16 stepper along minor axis
    long intery_q16 = (long)((yend + gradient) * 65536.0 + 0.5);
    long grad_q16 = (long)(gradient * 65536.0 + (gradient >= 0.0 ? 0.5 : -0.5));

    // Second endpoint
    int xend2 = round_to_int(x1);
    double yend2 = y1 + gradient * ((double)xend2 - x1);
    double xgap2 = fpart(x1 + 0.5);
    int xpxl2 = xend2;
    int ypxl2 = floor_to_int(yend2);

    uint c2a = to_q16(rfpart(yend2) * xgap2);
    uint c2b = to_q16(fpart(yend2) * xgap2);
    total_cov_q16 += (ulong)c2a + (ulong)c2b;
    if (steep) {
        f.blend_aa_q16(ypxl2, xpxl2, color_rgba, c2a);
        f.blend_aa_q16(ypxl2 + 1, xpxl2, color_rgba, c2b);
    } else {
        f.blend_aa_q16(xpxl2, ypxl2, color_rgba, c2a);
        f.blend_aa_q16(xpxl2, ypxl2 + 1, color_rgba, c2b);
    }

    // Main interior loop using 16.16 fixed-point fractional coverage
    for (int x = xpxl1 + 1; x < xpxl2; x++) {
        int iy = (int)(intery_q16 >> 16);
        uint frac = (uint)(intery_q16 & 0xFFFF);
        uint rfrac = 65536 - frac;
        total_cov_q16 += 65536;
        if (steep) {
            f.blend_aa_q16(iy, x, color_rgba, rfrac);
            f.blend_aa_q16(iy + 1, x, color_rgba, frac);
        } else {
            f.blend_aa_q16(x, iy, color_rgba, rfrac);
            f.blend_aa_q16(x, iy + 1, color_rgba, frac);
        }
        intery_q16 += grad_q16;
    }

    return total_cov_q16;
}
