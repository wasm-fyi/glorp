module burley_sss;

import core.simd;
import scene;

@nogc nothrow:

/// Christensen-Burley Normalized Diffusion radial weighting function (2*pi*r*R(r, d)):
///   w(r, d) = (exp(-r / d) + exp(-r / (3*d))) / (4 * d)
/// Exact integral from r=0..inf is 1.0 for every d > 0.
pragma(inline, true)
float4 burleyNormalizedProfile(float r, float4 d) {
    // Clamp d >= 0.05 to keep non-SSS channels stable
    float4 safeD = make4(
        d[0] > 0.05f ? d[0] : 0.05f,
        d[1] > 0.05f ? d[1] : 0.05f,
        d[2] > 0.05f ? d[2] : 0.05f,
        1.0f
    );
    float4 negR = splat4(-r);
    float4 e1 = exp4(negR / safeD);
    float4 e2 = exp4(negR / (safeD * splat4(3.0f)));
    return (e1 + e2) / (safeD * splat4(4.0f));
}

/// Jimenez-style separable 13-tap Christensen-Burley diffusion pass along (dx, dy)
/// with per-channel RGB mean-free-path and bilateral depth-discontinuity guard.
void separableBurleyPass(
    const(scene.SSSBuffer)* buf,
    const(float4)* srcIrrad,
    float4* dstIrrad,
    int dirX,
    int dirY,
    float worldScalePx
) {
    // Symmetric stratified sample offsets along axis [-6 .. +6]
    enum int HALF_TAPS = 6;
    enum float DEPTH_GUARD = 6.5f;

    for (size_t y = 0; y < scene.IMG_H; ++y) {
        for (size_t x = 0; x < scene.IMG_W; ++x) {
            size_t cIdx = y * scene.IMG_W + x;
            float4 mfp = buf.mfp[cIdx];
            if (mfp[3] <= 0.01f) {
                dstIrrad[cIdx] = srcIrrad[cIdx];
                continue;
            }

            float centerZ = buf.depth[cIdx];
            float stepPx = worldScalePx / (centerZ > 0.4f ? centerZ : 0.4f);
            if (stepPx > 2.2f) stepPx = 2.2f;

            float4 wSum = [0.0f, 0.0f, 0.0f, 0.0f];
            float4 acc  = [0.0f, 0.0f, 0.0f, 0.0f];

            for (int k = -HALF_TAPS; k <= HALF_TAPS; ++k) {
                float offPx = cast(float)k * stepPx;
                int sx = cast(int)x + cast(int)(offPx * cast(float)dirX + (offPx >= 0.0f ? 0.5f : -0.5f));
                int sy = cast(int)y + cast(int)(offPx * cast(float)dirY + (offPx >= 0.0f ? 0.5f : -0.5f));
                if (sx < 0) sx = 0;
                if (sx >= cast(int)scene.IMG_W) sx = cast(int)scene.IMG_W - 1;
                if (sy < 0) sy = 0;
                if (sy >= cast(int)scene.IMG_H) sy = cast(int)scene.IMG_H - 1;

                size_t sIdx = cast(size_t)sy * scene.IMG_W + cast(size_t)sx;
                float sampleZ = buf.depth[sIdx];
                float dz = scene.absF(sampleZ - centerZ);

                // Bilateral depth guard + non-SSS object isolation
                float sValid = (buf.mfp[sIdx][3] > 0.01f) ? 1.0f : 0.0f;
                float depthW = scene.expF(-dz * DEPTH_GUARD) * sValid;

                float rWorld = scene.absF(offPx) * 0.42f;
                float4 w = burleyNormalizedProfile(rWorld, mfp) * splat4(depthW);

                acc += srcIrrad[sIdx] * w;
                wSum += w;
            }

            float4 safeSum = make4(
                wSum[0] > 1e-6f ? wSum[0] : 1.0f,
                wSum[1] > 1e-6f ? wSum[1] : 1.0f,
                wSum[2] > 1e-6f ? wSum[2] : 1.0f,
                1.0f
            );
            dstIrrad[cIdx] = acc / safeSum;
        }
    }
}
