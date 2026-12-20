module gtao;

import core.simd;
import ldc.simd;
import math3d;
import gbuffer;

@nogc nothrow:

struct GtaoResult {
    float* rawAo;
    float* filteredAo;
    Vec3* multiBounceAo;
    ubyte* rgb;
    double rawAoSum;
    double mbAoSum;
    uint occludedPixels;
    uint openPixels;
}

// Evaluate Jimenez GTAO analytical slice integral for 4 slices simultaneously in SIMD128
private float4 gtaoIntegrateArc4(float4 h1, float4 h2, float4 n) {
    float4 sinN, cosN, cos2H1N, cos2H2N;
    for (int i = 0; i < 4; i++) {
        sinN[i] = sinf(n[i]);
        cosN[i] = cosf(n[i]);
        cos2H1N[i] = cosf(2.0f * h1[i] - n[i]);
        cos2H2N[i] = cosf(2.0f * h2[i] - n[i]);
    }
    float4 half = splat4(0.5f);
    float4 two = splat4(2.0f);
    float4 quarter = splat4(0.25f);
    float4 i1 = quarter * (-cos2H1N + cosN + two * h1 * sinN);
    float4 i2 = quarter * (-cos2H2N + cosN + two * h2 * sinN);
    return maxF4(splat4(0.0f), i1 + i2);
}

private float4 sampleHorizonCos4(
    const ref GBuffer gb,
    float px, float py,
    float4 dirX, float4 dirY,
    float stepRadiusPx,
    Vec3 vPos, Vec3 viewDir,
    float worldRadius, float falloffRange
) {
    float4 maxCos = splat4(-1.0f);
    enum int NUM_STEPS = 5;
    float invFalloff = 1.0f / fmaxf_s(1e-4f, falloffRange);

    for (int s = 1; s <= NUM_STEPS; s++) {
        float frac = cast(float)s / cast(float)NUM_STEPS;
        float rPx = fmaxf_s(1.0f, frac * stepRadiusPx);

        for (int lane = 0; lane < 4; lane++) {
            int sx = cast(int)(px + dirX[lane] * rPx + 0.5f);
            int sy = cast(int)(py + dirY[lane] * rPx + 0.5f);
            if (sx < 0 || sx >= cast(int)VIEW_W || sy < 0 || sy >= cast(int)VIEW_H) continue;
            size_t sidx = cast(size_t)sy * VIEW_W + cast(size_t)sx;
            if (gb.valid[sidx] == 0) continue;

            // Sample vector in view space (viewDir points toward camera, +Z = -posZ)
            Vec3 sPos = Vec3(gb.posX[sidx], gb.posY[sidx], -gb.posZ[sidx]);
            Vec3 hVec = sPos - vPos;
            float dist2 = dot3(hVec, hVec);
            if (dist2 < 1e-6f) continue;
            float dist = sqrtf_s(dist2);
            if (dist > worldRadius) continue;

            float horCos = clampf(dot3(hVec, viewDir) / dist, -1.0f, 1.0f);
            float falloff = clampf((dist - (worldRadius - falloffRange)) * invFalloff, 0.0f, 1.0f);
            // Blend horizon cosine toward -1 beyond falloff start (Jimenez thickness heuristic)
            float weighted = horCos * (1.0f - falloff) + (-1.0f) * falloff;
            if (weighted > maxCos[lane]) {
                maxCos[lane] = weighted;
            }
        }
    }
    return maxCos;
}

private Vec3 gtaoMultiBounce(float ao, Vec3 albedo) {
    Vec3 a = albedo * 2.0404f - Vec3(0.3324f, 0.3324f, 0.3324f);
    Vec3 b = albedo * -4.7951f + Vec3(0.6417f, 0.6417f, 0.6417f);
    Vec3 c = albedo * 2.7552f + Vec3(0.6903f, 0.6903f, 0.6903f);
    Vec3 x = (a * ao + b) * ao + c;
    Vec3 res = x * ao;
    return Vec3(
        fmaxf_s(ao, clampf(res.x, 0.0f, 1.0f)),
        fmaxf_s(ao, clampf(res.y, 0.0f, 1.0f)),
        fmaxf_s(ao, clampf(res.z, 0.0f, 1.0f))
    );
}

GtaoResult computeGtao(const ref GBuffer gb) {
    size_t nPix = VIEW_W * VIEW_H;
    float* rawAo = cast(float*)glorp_malloc(float.sizeof * nPix);
    float* filtAo = cast(float*)glorp_malloc(float.sizeof * nPix);
    Vec3* mbAo = cast(Vec3*)glorp_malloc(Vec3.sizeof * nPix);
    ubyte* rgb = cast(ubyte*)glorp_malloc(ubyte.sizeof * nPix * 3);

    enum float PI = 3.14159265f;
    enum float HALF_PI = 1.57079633f;
    enum float WORLD_RADIUS = 1.15f;
    enum float FALLOFF_RANGE = 0.38f;
    float projScale = cast(float)VIEW_H / (2.0f * gb.tanHalfFov);

    double rawSum = 0.0;

    // Pass 1: 4-slice SIMD128 GTAO horizon integrator
    for (uint py = 0; py < VIEW_H; py++) {
        for (uint px = 0; px < VIEW_W; px++) {
            size_t idx = py * VIEW_W + px;
            if (gb.valid[idx] == 0) {
                rawAo[idx] = 1.0f;
                continue;
            }

            Vec3 vPos = Vec3(gb.posX[idx], gb.posY[idx], -gb.posZ[idx]);
            Vec3 viewDir = norm3(vPos * -1.0f);
            Vec3 vNorm = norm3(Vec3(gb.normX[idx], gb.normY[idx], gb.normZ[idx]));

            float stepRadiusPx = clampf((WORLD_RADIUS * projScale) / fmaxf_s(0.25f, gb.posZ[idx]), 4.0f, 22.0f);

            // Spatial rotation pattern across 4x4 pixel tiles
            uint spatialIdx = ((py & 3u) << 2) | (px & 3u);
            float baseAngle = (cast(float)spatialIdx / 16.0f) * (PI * 0.25f);

            float4 dirX, dirY;
            for (int k = 0; k < 4; k++) {
                float phi = baseAngle + cast(float)k * (PI * 0.25f);
                dirX[k] = cosf(phi);
                dirY[k] = -sinf(phi); // screen +Y goes down while view +Y goes up
            }

            float4 cosH1 = sampleHorizonCos4(gb, cast(float)px, cast(float)py, dirX, dirY, stepRadiusPx, vPos, viewDir, WORLD_RADIUS, FALLOFF_RANGE);
            float4 cosH2 = sampleHorizonCos4(gb, cast(float)px, cast(float)py, -dirX, -dirY, stepRadiusPx, vPos, viewDir, WORLD_RADIUS, FALLOFF_RANGE);

            float4 h1Raw = fastAcos4(cosH1);
            float4 h2Raw = fastAcos4(cosH2);

            float4 nAngle4, projLen4;
            for (int k = 0; k < 4; k++) {
                Vec3 sliceDir = Vec3(dirX[k], -dirY[k], 0.0f);
                Vec3 planeN = norm3(cross3(sliceDir, viewDir));
                Vec3 orthoDir = cross3(viewDir, planeN);
                Vec3 projN = vNorm - planeN * dot3(vNorm, planeN);
                float pLen = sqrtf_s(fmaxf_s(1e-12f, dot3(projN, projN)));
                projLen4[k] = pLen;
                float cosN = clampf(dot3(projN, viewDir) / pLen, -1.0f, 1.0f);
                float sgn = dot3(projN, orthoDir) >= 0.0f ? 1.0f : -1.0f;
                float aN = sgn * fastAcos4(splat4(cosN))[0];
                nAngle4[k] = clampf(aN, -HALF_PI + 1e-4f, HALF_PI - 1e-4f);
            }

            float4 h1 = nAngle4 + minF4(h1Raw - nAngle4, splat4(HALF_PI));
            float4 h2 = nAngle4 + maxF4(-h2Raw - nAngle4, splat4(-HALF_PI));

            float4 sliceVis = gtaoIntegrateArc4(h1, h2, nAngle4) * projLen4;
            float ao = 0.25f * (sliceVis[0] + sliceVis[1] + sliceVis[2] + sliceVis[3]);
            ao = clampf(ao, 0.0f, 1.0f);
            rawAo[idx] = ao;
            rawSum += cast(double)ao;
        }
    }

    // Pass 2: Depth-aware 3x3 bilateral spatial filter + Jimenez multi-bounce AO + shading
    double mbSum = 0.0;
    uint occPix = 0;
    uint openPix = 0;
    Vec3 sunDir = norm3(Vec3(0.45f, 0.78f, 0.42f));

    for (uint py = 0; py < VIEW_H; py++) {
        for (uint px = 0; px < VIEW_W; px++) {
            size_t idx = py * VIEW_W + px;
            if (gb.valid[idx] == 0) {
                filtAo[idx] = 1.0f;
                mbAo[idx] = Vec3(1.0f, 1.0f, 1.0f);
                Vec3 bg = gb.albedo[idx];
                for (int c = 0; c < 3; c++) {
                    float val = c == 0 ? bg.x : (c == 1 ? bg.y : bg.z);
                    int q = cast(int)(clampf(val, 0.0f, 1.0f) * 255.0f + 0.5f);
                    rgb[idx * 3 + c] = cast(ubyte)q;
                }
                continue;
            }

            float z0 = gb.posZ[idx];
            float wSum = 0.0f;
            float aoSum = 0.0f;
            for (int dy = -1; dy <= 1; dy++) {
                int sy = cast(int)py + dy;
                if (sy < 0 || sy >= cast(int)VIEW_H) continue;
                for (int dx = -1; dx <= 1; dx++) {
                    int sx = cast(int)px + dx;
                    if (sx < 0 || sx >= cast(int)VIEW_W) continue;
                    size_t sidx = cast(size_t)sy * VIEW_W + cast(size_t)sx;
                    if (gb.valid[sidx] == 0) continue;
                    float dz = (gb.posZ[sidx] - z0) / fmaxf_s(0.5f, z0);
                    float w = 1.0f / (1.0f + 64.0f * dz * dz);
                    aoSum += rawAo[sidx] * w;
                    wSum += w;
                }
            }
            float fao = wSum > 0.0f ? clampf(aoSum / wSum, 0.0f, 1.0f) : rawAo[idx];
            filtAo[idx] = fao;
            if (fao < 0.65f) occPix++;
            else if (fao > 0.88f) openPix++;

            Vec3 alb = gb.albedo[idx];
            Vec3 mb = gtaoMultiBounce(fao, alb);
            mbAo[idx] = mb;
            mbSum += cast(double)(mb.x + mb.y + mb.z) / 3.0;

            Vec3 vn = norm3(Vec3(gb.normX[idx], gb.normY[idx], gb.normZ[idx]));
            float ndotl = fmaxf_s(0.0f, dot3(vn, sunDir));
            Vec3 sky = Vec3(0.42f, 0.48f, 0.58f) * mb;
            Vec3 sun = Vec3(0.85f, 0.80f, 0.72f) * ndotl;
            Vec3 lit = alb * (sky + sun);

            for (int c = 0; c < 3; c++) {
                float val = c == 0 ? lit.x : (c == 1 ? lit.y : lit.z);
                float tm = val / (1.0f + val);
                float gm = powf(clampf(tm, 0.0f, 1.0f), 1.0f / 2.2f);
                int q = cast(int)(gm * 255.0f + 0.5f);
                rgb[idx * 3 + c] = cast(ubyte)(q < 0 ? 0 : (q > 255 ? 255 : q));
            }
        }
    }

    return GtaoResult(rawAo, filtAo, mbAo, rgb, rawSum, mbSum, occPix, openPix);
}
