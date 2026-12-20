module raster_bc;

import core.simd;
import ldc.intrinsics;

@nogc nothrow:

enum size_t GRID_SIZE = 128;
enum size_t GRID_PIXELS = GRID_SIZE * GRID_SIZE;

struct DiffusionCurve {
    float x0, y0;
    float x1, y1;
    float x2, y2;
    float x3, y3;
    float4 colL0, colL1;
    float4 colR0, colR1;
}

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float4 lerp4(float4 a, float4 b, float t) {
    return a + (b - a) * splat4(t);
}

private void setDirichletPixel(
    float4* u,
    ubyte* mask,
    int x,
    int y,
    float4 color
) {
    if (x < 0 || y < 0 || x >= cast(int)GRID_SIZE || y >= cast(int)GRID_SIZE) return;
    size_t idx = cast(size_t)y * GRID_SIZE + cast(size_t)x;
    u[idx] = color;
    mask[idx] = 1;
}

void rasterizeCurveBC(
    const(DiffusionCurve)* curves,
    size_t numCurves,
    float4* u,
    ubyte* mask
) {
    // Clear grid & mask
    float4 bg = [0.12f, 0.14f, 0.18f, 1.0f];
    for (size_t i = 0; i < GRID_PIXELS; ++i) {
        u[i] = bg;
        mask[i] = 0;
    }

    // Outer frame border Dirichlet BC (soft ambient vignette)
    for (int i = 0; i < cast(int)GRID_SIZE; ++i) {
        float fi = cast(float)i / cast(float)(GRID_SIZE - 1);
        float4 topCol = lerp4([0.08f, 0.11f, 0.22f, 1.0f], [0.18f, 0.12f, 0.28f, 1.0f], fi);
        float4 botCol = lerp4([0.05f, 0.08f, 0.14f, 1.0f], [0.14f, 0.09f, 0.18f, 1.0f], fi);
        setDirichletPixel(u, mask, i, 0, topCol);
        setDirichletPixel(u, mask, i, cast(int)GRID_SIZE - 1, botCol);
        setDirichletPixel(u, mask, 0, i, lerp4([0.08f, 0.11f, 0.22f, 1.0f], [0.05f, 0.08f, 0.14f, 1.0f], fi));
        setDirichletPixel(u, mask, cast(int)GRID_SIZE - 1, i, lerp4([0.18f, 0.12f, 0.28f, 1.0f], [0.14f, 0.09f, 0.18f, 1.0f], fi));
    }

    // Rasterize each cubic diffusion curve with asymmetric left/right color boundaries
    enum int STEPS = 192;
    for (size_t c = 0; c < numCurves; ++c) {
        DiffusionCurve dc = curves[c];
        for (int s = 0; s <= STEPS; ++s) {
            float t = cast(float)s / cast(float)STEPS;
            float omt = 1.0f - t;
            float omt2 = omt * omt;
            float t2 = t * t;

            float b0 = omt2 * omt;
            float b1 = 3.0f * omt2 * t;
            float b2 = 3.0f * omt * t2;
            float b3 = t2 * t;

            float px = b0 * dc.x0 + b1 * dc.x1 + b2 * dc.x2 + b3 * dc.x3;
            float py = b0 * dc.y0 + b1 * dc.y1 + b2 * dc.y2 + b3 * dc.y3;

            // Derivative tangent (dx, dy)
            float dx = 3.0f * omt2 * (dc.x1 - dc.x0) + 6.0f * omt * t * (dc.x2 - dc.x1) + 3.0f * t2 * (dc.x3 - dc.x2);
            float dy = 3.0f * omt2 * (dc.y1 - dc.y0) + 6.0f * omt * t * (dc.y2 - dc.y1) + 3.0f * t2 * (dc.y3 - dc.y2);
            float dlen = llvm_sqrt(dx * dx + dy * dy);
            if (dlen < 1e-4f) continue;

            // Unit normal n = (-dy, dx) / dlen
            float nx = -dy / dlen;
            float ny = dx / dlen;

            float4 cL = lerp4(dc.colL0, dc.colL1, t);
            float4 cR = lerp4(dc.colR0, dc.colR1, t);

            int lx = cast(int)(px + nx * 0.85f + 0.5f);
            int ly = cast(int)(py + ny * 0.85f + 0.5f);
            int rx = cast(int)(px - nx * 0.85f + 0.5f);
            int ry = cast(int)(py - ny * 0.85f + 0.5f);

            setDirichletPixel(u, mask, lx, ly, cL);
            if (rx != lx || ry != ly) {
                setDirichletPixel(u, mask, rx, ry, cR);
            }
        }
    }
}

size_t buildVectorScene(DiffusionCurve* outCurves) {
    size_t n = 0;

    // 1. Shaded sphere silhouette (4 cubic arcs forming a circle of radius 34 centered at 64, 64)
    enum float CX = 64.0f;
    enum float CY = 64.0f;
    enum float R = 34.0f;
    enum float K = R * 0.55228475f;

    float4 rimGlow = [0.95f, 0.52f, 0.18f, 1.0f];
    float4 shadowSide = [0.06f, 0.09f, 0.24f, 1.0f];
    float4 warmInner = [0.98f, 0.78f, 0.38f, 1.0f];
    float4 coolOuter = [0.10f, 0.16f, 0.34f, 1.0f];

    // Top-right quadrant
    outCurves[n++] = DiffusionCurve(
        CX, CY - R, CX + K, CY - R, CX + R, CY - K, CX + R, CY,
        coolOuter, [0.16f, 0.28f, 0.45f, 1.0f],
        warmInner, rimGlow
    );
    // Bottom-right quadrant
    outCurves[n++] = DiffusionCurve(
        CX + R, CY, CX + R, CY + K, CX + K, CY + R, CX, CY + R,
        [0.16f, 0.28f, 0.45f, 1.0f], coolOuter,
        rimGlow, shadowSide
    );
    // Bottom-left quadrant
    outCurves[n++] = DiffusionCurve(
        CX, CY + R, CX - K, CY + R, CX - R, CY + K, CX - R, CY,
        coolOuter, [0.08f, 0.12f, 0.26f, 1.0f],
        shadowSide, [0.28f, 0.22f, 0.46f, 1.0f]
    );
    // Top-left quadrant
    outCurves[n++] = DiffusionCurve(
        CX - R, CY, CX - R, CY - K, CX - K, CY - R, CX, CY - R,
        [0.08f, 0.12f, 0.26f, 1.0f], coolOuter,
        [0.28f, 0.22f, 0.46f, 1.0f], warmInner
    );

    // 2. Specular highlight crescent inside sphere
    outCurves[n++] = DiffusionCurve(
        46.0f, 44.0f, 54.0f, 36.0f, 68.0f, 36.0f, 76.0f, 46.0f,
        [0.99f, 0.96f, 0.88f, 1.0f], [0.99f, 0.90f, 0.65f, 1.0f],
        [0.85f, 0.58f, 0.28f, 1.0f], [0.92f, 0.45f, 0.22f, 1.0f]
    );

    // 3. Sweeping S-ribbon foreground wave
    outCurves[n++] = DiffusionCurve(
        10.0f, 102.0f, 42.0f, 78.0f, 82.0f, 118.0f, 118.0f, 86.0f,
        [0.18f, 0.82f, 0.78f, 1.0f], [0.42f, 0.95f, 0.62f, 1.0f],
        [0.05f, 0.18f, 0.28f, 1.0f], [0.12f, 0.24f, 0.36f, 1.0f]
    );

    // 4. Upper aurora arc
    outCurves[n++] = DiffusionCurve(
        12.0f, 24.0f, 44.0f, 10.0f, 86.0f, 34.0f, 116.0f, 18.0f,
        [0.72f, 0.28f, 0.88f, 1.0f], [0.95f, 0.45f, 0.68f, 1.0f],
        [0.14f, 0.12f, 0.28f, 1.0f], [0.20f, 0.15f, 0.32f, 1.0f]
    );

    // 5. Petal / leaf accent curves
    outCurves[n++] = DiffusionCurve(
        22.0f, 68.0f, 14.0f, 48.0f, 26.0f, 36.0f, 34.0f, 54.0f,
        [0.92f, 0.34f, 0.46f, 1.0f], [0.98f, 0.68f, 0.42f, 1.0f],
        [0.14f, 0.18f, 0.30f, 1.0f], [0.14f, 0.18f, 0.30f, 1.0f]
    );
    outCurves[n++] = DiffusionCurve(
        96.0f, 56.0f, 114.0f, 42.0f, 118.0f, 68.0f, 102.0f, 74.0f,
        [0.34f, 0.72f, 0.96f, 1.0f], [0.68f, 0.90f, 0.98f, 1.0f],
        [0.12f, 0.16f, 0.28f, 1.0f], [0.12f, 0.16f, 0.28f, 1.0f]
    );

    return n;
}
