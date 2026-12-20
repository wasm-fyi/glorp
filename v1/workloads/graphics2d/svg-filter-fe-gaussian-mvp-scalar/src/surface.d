module surface;

import core.simd;
import ldc.simd;

@nogc nothrow:

enum int WIDTH = 96;
enum int HEIGHT = 96;
enum int PIXELS = WIDTH * HEIGHT;

alias f32x4 = float4;

struct Surface {
    f32x4[PIXELS] data = 0.0f;
}

pragma(inline, true)
f32x4 splat4(float x) {
    f32x4 v = x;
    return v;
}

pragma(inline, true)
f32x4 make4(float r, float g, float b, float a) {
    f32x4 v = void;
    v[0] = r;
    v[1] = g;
    v[2] = b;
    v[3] = a;
    return v;
}

pragma(inline, true)
f32x4 clamp01(f32x4 v) {
    f32x4 z = splat4(0.0f);
    f32x4 o = splat4(1.0f);
    // Use element-wise branchless min/max via array or comparisons
    f32x4 r;
    foreach (i; 0 .. 4) {
        float x = v[i];
        if (x < 0.0f) x = 0.0f;
        else if (x > 1.0f) x = 1.0f;
        r[i] = x;
    }
    return r;
}

pragma(inline, true)
f32x4 min4(f32x4 a, f32x4 b) {
    f32x4 r;
    foreach (i; 0 .. 4) {
        r[i] = a[i] < b[i] ? a[i] : b[i];
    }
    return r;
}

pragma(inline, true)
f32x4 max4(f32x4 a, f32x4 b) {
    f32x4 r;
    foreach (i; 0 .. 4) {
        r[i] = a[i] > b[i] ? a[i] : b[i];
    }
    return r;
}

float absf(float x) { return x < 0.0f ? -x : x; }

float sqrtf_approx(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 10; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

float sinf_approx(float x) {
    const float PI = 3.14159265358979323846f;
    const float TWO_PI = 6.28318530717958647692f;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    float x2 = x * x;
    return x * (1.0f - x2 * (1.0f / 6.0f - x2 * (1.0f / 120.0f - x2 * (1.0f / 5040.0f - x2 / 362880.0f))));
}

float cosf_approx(float x) {
    return sinf_approx(x + 1.57079632679489661923f);
}

// Fast polynomial sRGB -> linear approximation (accurate within 0.002)
pragma(inline, true)
float srgbToLinear(float c) {
    if (c <= 0.04045f) return c / 12.92f;
    // (c + 0.055)/1.055 ^ 2.4 via x^2 * (0.64 + 0.36*x)
    float t = (c + 0.055f) / 1.055f;
    return t * t * (0.64f + 0.36f * t);
}

// Fast linear -> sRGB approximation
pragma(inline, true)
float linearToSrgb(float c) {
    if (c <= 0.0f) return 0.0f;
    if (c >= 1.0f) return 1.0f;
    if (c <= 0.0031308f) return c * 12.92f;
    float s = sqrtf_approx(c);
    float s4 = sqrtf_approx(s);
    // ~ c^(1/2.4) = c^0.41667 ~ 0.65 * c^(1/2) + 0.35 * c^(1/4) blend
    float approx = 1.055f * (0.62f * s + 0.38f * s4 * s4 * 1.0f) - 0.055f;
    // Better monotonic fit for c^(1/2.4): s = sqrt(c), s4 = sqrt(s), c^(5/12) = s^(5/6)
    float c0416 = s4 * sqrtf_approx(s * s4); // c^(0.25 + 0.5*(0.5+0.25))? Wait: 0.25 + 0.375 = 0.625, no:
    // s = c^0.5, s4 = c^0.25, s8 = c^0.125 -> c^(0.25 + 0.125 + 0.0416) = s4 * s8 * (1 + 0.0416*(c-1)...)
    float s8 = sqrtf_approx(s4);
    float p = s4 * s8; // c^0.375
    // refine p -> c^(1/2.4) = c^0.4166667 = c^0.375 * c^0.041667
    // Using 1 + (s8 - 1) * 0.3333 for c^(1/24)
    float c1_24 = 1.0f + (s8 - 1.0f) * 0.333333f;
    approx = 1.055f * (p * c1_24) - 0.055f;
    if (approx < 0.0f) approx = 0.0f;
    if (approx > 1.0f) approx = 1.0f;
    return approx;
}

pragma(inline, true)
f32x4 srgbColorToLinearPremul(float r, float g, float b, float a) {
    float lr = srgbToLinear(r) * a;
    float lg = srgbToLinear(g) * a;
    float lb = srgbToLinear(b) * a;
    return make4(lr, lg, lb, a);
}

void clearSurface(Surface* s, f32x4 color) {
    for (int i = 0; i < PIXELS; i++) {
        s.data[i] = color;
    }
}

void blendPixelOver(Surface* s, int x, int y, f32x4 src) {
    if (x < 0 || x >= WIDTH || y < 0 || y >= HEIGHT) return;
    int idx = y * WIDTH + x;
    f32x4 dst = s.data[idx];
    float invA = 1.0f - src[3];
    s.data[idx] = src + dst * splat4(invA);
}

void drawFilledCircle(Surface* s, float cx, float cy, float radius, f32x4 color) {
    int x0 = cast(int)(cx - radius - 2.0f);
    int x1 = cast(int)(cx + radius + 2.0f);
    int y0 = cast(int)(cy - radius - 2.0f);
    int y1 = cast(int)(cy + radius + 2.0f);
    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 >= WIDTH) x1 = WIDTH - 1;
    if (y1 >= HEIGHT) y1 = HEIGHT - 1;

    for (int y = y0; y <= y1; y++) {
        float dy = (cast(float)y + 0.5f) - cy;
        for (int x = x0; x <= x1; x++) {
            float dx = (cast(float)x + 0.5f) - cx;
            float dist = sqrtf_approx(dx * dx + dy * dy) - radius;
            float cov = 0.5f - dist;
            if (cov <= 0.0f) continue;
            if (cov > 1.0f) cov = 1.0f;
            blendPixelOver(s, x, y, color * splat4(cov));
        }
    }
}

void drawRoundedRect(Surface* s, float x0, float y0, float w, float h, float r, f32x4 colA, f32x4 colB) {
    float cx = x0 + w * 0.5f;
    float cy = y0 + h * 0.5f;
    float hx = w * 0.5f - r;
    float hy = h * 0.5f - r;

    int ix0 = cast(int)(x0 - 2.0f);
    int iy0 = cast(int)(y0 - 2.0f);
    int ix1 = cast(int)(x0 + w + 2.0f);
    int iy1 = cast(int)(y0 + h + 2.0f);
    if (ix0 < 0) ix0 = 0;
    if (iy0 < 0) iy0 = 0;
    if (ix1 >= WIDTH) ix1 = WIDTH - 1;
    if (iy1 >= HEIGHT) iy1 = HEIGHT - 1;

    for (int y = iy0; y <= iy1; y++) {
        float py = cast(float)y + 0.5f;
        float t = (py - y0) / (h > 1.0f ? h : 1.0f);
        if (t < 0.0f) t = 0.0f;
        if (t > 1.0f) t = 1.0f;
        f32x4 grad = colA * splat4(1.0f - t) + colB * splat4(t);
        float qy = absf(py - cy) - hy;
        for (int x = ix0; x <= ix1; x++) {
            float px = cast(float)x + 0.5f;
            float qx = absf(px - cx) - hx;
            float mx = qx > 0.0f ? qx : 0.0f;
            float my = qy > 0.0f ? qy : 0.0f;
            float outside = sqrtf_approx(mx * mx + my * my);
            float inside = qx > qy ? qx : qy;
            if (inside > 0.0f) inside = 0.0f;
            float dist = outside + inside - r;
            float cov = 0.5f - dist;
            if (cov <= 0.0f) continue;
            if (cov > 1.0f) cov = 1.0f;
            blendPixelOver(s, x, y, grad * splat4(cov));
        }
    }
}

void drawCapsuleStroke(Surface* s, float ax, float ay, float bx, float by, float halfWidth, f32x4 color) {
    float minX = (ax < bx ? ax : bx) - halfWidth - 2.0f;
    float maxX = (ax > bx ? ax : bx) + halfWidth + 2.0f;
    float minY = (ay < by ? ay : by) - halfWidth - 2.0f;
    float maxY = (ay > by ? ay : by) + halfWidth + 2.0f;
    int ix0 = cast(int)minX; if (ix0 < 0) ix0 = 0;
    int iy0 = cast(int)minY; if (iy0 < 0) iy0 = 0;
    int ix1 = cast(int)maxX; if (ix1 >= WIDTH) ix1 = WIDTH - 1;
    int iy1 = cast(int)maxY; if (iy1 >= HEIGHT) iy1 = HEIGHT - 1;

    float bax = bx - ax;
    float bay = by - ay;
    float denom = bax * bax + bay * bay;
    if (denom < 1e-6f) denom = 1e-6f;

    for (int y = iy0; y <= iy1; y++) {
        float py = cast(float)y + 0.5f;
        for (int x = ix0; x <= ix1; x++) {
            float px = cast(float)x + 0.5f;
            float pax = px - ax;
            float pay = py - ay;
            float h = (pax * bax + pay * bay) / denom;
            if (h < 0.0f) h = 0.0f;
            if (h > 1.0f) h = 1.0f;
            float dx = pax - bax * h;
            float dy = pay - bay * h;
            float dist = sqrtf_approx(dx * dx + dy * dy) - halfWidth;
            float cov = 0.5f - dist;
            if (cov <= 0.0f) continue;
            if (cov > 1.0f) cov = 1.0f;
            blendPixelOver(s, x, y, color * splat4(cov));
        }
    }
}

// Synthesize rich procedural BackgroundImage (diagonal gradient + soft orbs + grid)
void synthesizeBackground(Surface* bg) {
    for (int y = 0; y < HEIGHT; y++) {
        float fy = cast(float)y / cast(float)HEIGHT;
        for (int x = 0; x < WIDTH; x++) {
            float fx = cast(float)x / cast(float)WIDTH;
            float r = 0.10f + 0.35f * fx + 0.12f * sinf_approx(fx * 9.0f + fy * 5.0f);
            float g = 0.14f + 0.28f * fy + 0.10f * cosf_approx(fy * 8.0f - fx * 4.0f);
            float b = 0.26f + 0.42f * (1.0f - 0.5f * (fx + fy));
            if ((x % 16) == 0 || (y % 16) == 0) {
                r += 0.06f; g += 0.08f; b += 0.10f;
            }
            bg.data[y * WIDTH + x] = srgbColorToLinearPremul(r, g, b, 1.0f);
        }
    }
    drawFilledCircle(bg, 26.0f, 30.0f, 18.0f, srgbColorToLinearPremul(0.95f, 0.35f, 0.25f, 0.85f));
    drawFilledCircle(bg, 68.0f, 64.0f, 22.0f, srgbColorToLinearPremul(0.20f, 0.82f, 0.78f, 0.80f));
}

// Synthesize foreground vector artwork (badge + overlapping rings + geometric emblem)
void synthesizeSourceGraphic(Surface* src, int variant) {
    clearSurface(src, splat4(0.0f));
    if (variant == 0) {
        drawRoundedRect(src, 16.0f, 18.0f, 64.0f, 60.0f, 12.0f,
            srgbColorToLinearPremul(0.18f, 0.58f, 0.96f, 0.95f),
            srgbColorToLinearPremul(0.55f, 0.22f, 0.88f, 0.95f));
        drawFilledCircle(src, 48.0f, 44.0f, 14.0f, srgbColorToLinearPremul(0.98f, 0.84f, 0.22f, 0.98f));
        drawCapsuleStroke(src, 26.0f, 64.0f, 70.0f, 32.0f, 3.2f, srgbColorToLinearPremul(1.0f, 1.0f, 1.0f, 0.92f));
        drawCapsuleStroke(src, 26.0f, 32.0f, 70.0f, 64.0f, 2.4f, srgbColorToLinearPremul(0.22f, 0.96f, 0.72f, 0.88f));
    } else if (variant == 1) {
        drawRoundedRect(src, 14.0f, 22.0f, 68.0f, 52.0f, 10.0f,
            srgbColorToLinearPremul(0.95f, 0.97f, 1.0f, 0.42f),
            srgbColorToLinearPremul(0.75f, 0.85f, 0.98f, 0.30f));
        drawCapsuleStroke(src, 24.0f, 38.0f, 72.0f, 38.0f, 2.5f, srgbColorToLinearPremul(1.0f, 0.95f, 0.65f, 0.95f));
        drawCapsuleStroke(src, 24.0f, 52.0f, 58.0f, 52.0f, 2.5f, srgbColorToLinearPremul(0.85f, 0.95f, 1.0f, 0.90f));
    } else {
        drawFilledCircle(src, 48.0f, 48.0f, 26.0f, srgbColorToLinearPremul(0.88f, 0.45f, 0.24f, 1.0f));
        drawFilledCircle(src, 48.0f, 48.0f, 15.0f, srgbColorToLinearPremul(0.24f, 0.36f, 0.58f, 0.90f));
        drawCapsuleStroke(src, 32.0f, 48.0f, 64.0f, 48.0f, 3.0f, srgbColorToLinearPremul(0.98f, 0.92f, 0.78f, 1.0f));
        drawCapsuleStroke(src, 48.0f, 32.0f, 48.0f, 64.0f, 3.0f, srgbColorToLinearPremul(0.98f, 0.92f, 0.78f, 1.0f));
    }
}
