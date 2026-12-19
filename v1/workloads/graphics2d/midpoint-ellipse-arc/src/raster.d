module raster;

import ldc.intrinsics : llvm_sqrt;

enum int CANVAS_W = 256;
enum int CANVAS_H = 256;
enum float PI = 3.14159265358979323846f;
enum float TWO_PI = 6.28318530717958647692f;

struct ClipRect {
    int x0, y0, x1, y1; // [x0, x1) x [y0, y1)
}

struct Canvas {
    ubyte[CANVAS_W * CANVAS_H * 4] pixels;
    ClipRect clip;
    uint plotCount;
}

pragma(inline, true)
private int minInt(int a, int b) { return a < b ? a : b; }

pragma(inline, true)
private int maxInt(int a, int b) { return a > b ? a : b; }

pragma(inline, true)
private float clamp01(float v) {
    if (v < 0.0f) return 0.0f;
    if (v > 1.0f) return 1.0f;
    return v;
}

pragma(inline, true)
private float absf(float v) { return v < 0.0f ? -v : v; }

// Pure deterministic atan2 approximation (max error < 0.0003 rad)
private float fastAtan2(float y, float x) {
    if (x == 0.0f && y == 0.0f) return 0.0f;
    float ax = absf(x);
    float ay = absf(y);
    float a = (ax < ay) ? (ax / ay) : (ay / ax);
    float s = a * a;
    float r = ((-0.0464964749f * s + 0.15931422f) * s - 0.327622764f) * s * a + a;
    if (ay > ax) r = 1.57079637f - r;
    if (x < 0.0f) r = PI - r;
    if (y < 0.0f) r = -r;
    return r;
}

private float wrapTwoPi(float a) {
    while (a < 0.0f) a += TWO_PI;
    while (a >= TWO_PI) a -= TWO_PI;
    return a;
}

private float fastSin(float a) {
    float x = wrapTwoPi(a);
    if (x > PI) x -= TWO_PI;
    // Bhaskara/Taylor-hybrid 7th-order minimax polynomial on [-pi, pi]
    if (x > 1.57079637f) x = PI - x;
    else if (x < -1.57079637f) x = -PI - x;
    float x2 = x * x;
    return x * (1.0f - x2 * (0.16666667f - x2 * (0.00833333f - 0.00019841f * x2)));
}

private float fastCos(float a) {
    return fastSin(a + 1.57079637f);
}

void clearCanvas(Canvas* c, ubyte r, ubyte g, ubyte b) {
    c.clip = ClipRect(0, 0, CANVAS_W, CANVAS_H);
    c.plotCount = 0;
    for (int i = 0; i < CANVAS_W * CANVAS_H; i++) {
        int idx = i * 4;
        c.pixels[idx + 0] = r;
        c.pixels[idx + 1] = g;
        c.pixels[idx + 2] = b;
        c.pixels[idx + 3] = 255;
    }
}

void blendPixel(Canvas* c, int x, int y, ubyte sr, ubyte sg, ubyte sb, float alpha) {
    if (x < c.clip.x0 || x >= c.clip.x1 || y < c.clip.y0 || y >= c.clip.y1) return;
    if (alpha <= 0.001f) return;
    float a = alpha >= 1.0f ? 1.0f : alpha;
    float inv = 1.0f - a;
    int idx = (y * CANVAS_W + x) * 4;
    float nr = cast(float)sr * a + cast(float)c.pixels[idx + 0] * inv;
    float ng = cast(float)sg * a + cast(float)c.pixels[idx + 1] * inv;
    float nb = cast(float)sb * a + cast(float)c.pixels[idx + 2] * inv;
    c.pixels[idx + 0] = cast(ubyte)(nr + 0.5f);
    c.pixels[idx + 1] = cast(ubyte)(ng + 0.5f);
    c.pixels[idx + 2] = cast(ubyte)(nb + 0.5f);
    c.plotCount++;
}

private void plotSpan(Canvas* c, int y, int xStart, int xEnd, ubyte sr, ubyte sg, ubyte sb, float alpha) {
    if (y < c.clip.y0 || y >= c.clip.y1) return;
    int xs = maxInt(xStart, c.clip.x0);
    int xe = minInt(xEnd, c.clip.x1 - 1);
    for (int x = xs; x <= xe; x++) {
        blendPixel(c, x, y, sr, sg, sb, alpha);
    }
}

void drawMidpointCircle(Canvas* c, int cx, int cy, int radius, ubyte r, ubyte g, ubyte b, float alpha) {
    if (radius <= 0) {
        blendPixel(c, cx, cy, r, g, b, alpha);
        return;
    }
    int x = 0;
    int y = radius;
    int d = 1 - radius;

    while (x <= y) {
        blendPixel(c, cx + x, cy + y, r, g, b, alpha);
        blendPixel(c, cx - x, cy + y, r, g, b, alpha);
        blendPixel(c, cx + x, cy - y, r, g, b, alpha);
        blendPixel(c, cx - x, cy - y, r, g, b, alpha);
        if (x != y) {
            blendPixel(c, cx + y, cy + x, r, g, b, alpha);
            blendPixel(c, cx - y, cy + x, r, g, b, alpha);
            blendPixel(c, cx + y, cy - x, r, g, b, alpha);
            blendPixel(c, cx - y, cy - x, r, g, b, alpha);
        }
        if (d < 0) {
            d += 2 * x + 3;
        } else {
            d += 2 * (x - y) + 5;
            y--;
        }
        x++;
    }
}

void fillMidpointCircle(Canvas* c, int cx, int cy, int radius, ubyte r, ubyte g, ubyte b, float alpha) {
    if (radius <= 0) {
        blendPixel(c, cx, cy, r, g, b, alpha);
        return;
    }
    int x = 0;
    int y = radius;
    int d = 1 - radius;

    while (x <= y) {
        plotSpan(c, cy + y, cx - x, cx + x, r, g, b, alpha);
        if (y != 0) plotSpan(c, cy - y, cx - x, cx + x, r, g, b, alpha);
        if (x != y) {
            plotSpan(c, cy + x, cx - y, cx + y, r, g, b, alpha);
            if (x != 0) plotSpan(c, cy - x, cx - y, cx + y, r, g, b, alpha);
        }
        if (d < 0) {
            d += 2 * x + 3;
        } else {
            d += 2 * (x - y) + 5;
            y--;
        }
        x++;
    }
}

void drawMidpointEllipse(Canvas* c, int cx, int cy, int rx, int ry, ubyte r, ubyte g, ubyte b, float alpha) {
    if (rx <= 0 || ry <= 0) return;

    long rx2 = cast(long)rx * cast(long)rx;
    long ry2 = cast(long)ry * cast(long)ry;
    long twoRx2 = 2 * rx2;
    long twoRy2 = 2 * ry2;

    long x = 0;
    long y = ry;
    long px = 0;
    long py = twoRx2 * y;

    // Region 1 (scaled by 4 for exact integer arithmetic)
    long d1 = 4 * ry2 - 4 * rx2 * ry + rx2;
    while (px < py) {
        int ix = cast(int)x;
        int iy = cast(int)y;
        blendPixel(c, cx + ix, cy + iy, r, g, b, alpha);
        if (ix != 0) blendPixel(c, cx - ix, cy + iy, r, g, b, alpha);
        if (iy != 0) {
            blendPixel(c, cx + ix, cy - iy, r, g, b, alpha);
            if (ix != 0) blendPixel(c, cx - ix, cy - iy, r, g, b, alpha);
        }

        x++;
        px += twoRy2;
        if (d1 < 0) {
            d1 += 4 * px + 4 * ry2;
        } else {
            y--;
            py -= twoRx2;
            d1 += 4 * px - 4 * py + 4 * ry2;
        }
    }

    // Region 2 (scaled by 4)
    long x2p1 = 2 * x + 1;
    long ym1 = y - 1;
    long d2 = ry2 * x2p1 * x2p1 + 4 * rx2 * ym1 * ym1 - 4 * rx2 * ry2;
    while (y >= 0) {
        int ix = cast(int)x;
        int iy = cast(int)y;
        blendPixel(c, cx + ix, cy + iy, r, g, b, alpha);
        if (ix != 0) blendPixel(c, cx - ix, cy + iy, r, g, b, alpha);
        if (iy != 0) {
            blendPixel(c, cx + ix, cy - iy, r, g, b, alpha);
            if (ix != 0) blendPixel(c, cx - ix, cy - iy, r, g, b, alpha);
        }

        y--;
        py -= twoRx2;
        if (d2 > 0) {
            d2 += 4 * rx2 - 4 * py;
        } else {
            x++;
            px += twoRy2;
            d2 += 4 * px - 4 * py + 4 * rx2;
        }
    }
}

void drawThickEllipseArcAA(
    Canvas* c,
    float cx, float cy,
    float rx, float ry,
    float thickness,
    float startAngle, float sweepAngle,
    ubyte sr, ubyte sg, ubyte sb, float opacity
) {
    if (rx <= 0.5f || ry <= 0.5f || sweepAngle <= 0.0f) return;

    float halfW = thickness * 0.5f;
    float pad = halfW + 1.5f;
    int bx0 = maxInt(c.clip.x0, cast(int)(cx - rx - pad));
    int bx1 = minInt(c.clip.x1 - 1, cast(int)(cx + rx + pad) + 1);
    int by0 = maxInt(c.clip.y0, cast(int)(cy - ry - pad));
    int by1 = minInt(c.clip.y1 - 1, cast(int)(cy + ry + pad) + 1);
    if (bx0 > bx1 || by0 > by1) return;

    float invRx2 = 1.0f / (rx * rx);
    float invRy2 = 1.0f / (ry * ry);
    float invRx4 = invRx2 * invRx2;
    float invRy4 = invRy2 * invRy2;

    float aStart = wrapTwoPi(startAngle);
    float aSweep = sweepAngle > TWO_PI ? TWO_PI : sweepAngle;
    float aEnd = aStart + aSweep;

    float cap0x = cx + rx * fastCos(aStart);
    float cap0y = cy + ry * fastSin(aStart);
    float cap1x = cx + rx * fastCos(aEnd);
    float cap1y = cy + ry * fastSin(aEnd);

    for (int y = by0; y <= by1; y++) {
        float dy = (cast(float)y + 0.5f) - cy;
        float dy2 = dy * dy;
        for (int x = bx0; x <= bx1; x++) {
            float dx = (cast(float)x + 0.5f) - cx;
            float dx2 = dx * dx;

            float norm2 = dx2 * invRx2 + dy2 * invRy2;
            float norm = llvm_sqrt(norm2 + 1e-8f);
            float grad = llvm_sqrt(dx2 * invRx4 + dy2 * invRy4 + 1e-10f) / norm;
            float radialDist = absf(norm - 1.0f) / (grad + 1e-5f);

            float ang = wrapTwoPi(fastAtan2(dy, dx));
            float rel = ang - aStart;
            if (rel < 0.0f) rel += TWO_PI;

            float dist;
            if (rel <= aSweep) {
                dist = radialDist;
            } else {
                float d0x = (cast(float)x + 0.5f) - cap0x;
                float d0y = (cast(float)y + 0.5f) - cap0y;
                float d1x = (cast(float)x + 0.5f) - cap1x;
                float d1y = (cast(float)y + 0.5f) - cap1y;
                float d0 = llvm_sqrt(d0x * d0x + d0y * d0y);
                float d1 = llvm_sqrt(d1x * d1x + d1y * d1y);
                dist = d0 < d1 ? d0 : d1;
            }

            float cov = clamp01(halfW + 0.65f - dist) * opacity;
            if (cov > 0.002f) {
                blendPixel(c, x, y, sr, sg, sb, cov);
            }
        }
    }
}
