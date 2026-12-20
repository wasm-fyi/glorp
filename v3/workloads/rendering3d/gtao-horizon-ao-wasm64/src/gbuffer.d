module gbuffer;

import math3d;

@nogc nothrow:

enum uint VIEW_W = 96;
enum uint VIEW_H = 96;

struct GBuffer {
    float* posX;
    float* posY;
    float* posZ; // positive view-space depth
    float* normX;
    float* normY;
    float* normZ;
    Vec3* albedo;
    ubyte* valid;
    float tanHalfFov;
    float aspect;
}

private void hitPlane(
    Vec3 ro, Vec3 rd, Vec3 p0, Vec3 n, Vec3 alb,
    ref float bestT, ref Vec3 outP, ref Vec3 outN, ref Vec3 outAlb
) {
    float denom = dot3(rd, n);
    if (denom > -1e-6f && denom < 1e-6f) return;
    float t = dot3(p0 - ro, n) / denom;
    if (t > 0.1f && t < bestT) {
        bestT = t;
        outP = ro + rd * t;
        outN = denom < 0.0f ? n : n * -1.0f;
        outAlb = alb;
    }
}

private void hitSphere(
    Vec3 ro, Vec3 rd, Vec3 c, float r, Vec3 alb,
    ref float bestT, ref Vec3 outP, ref Vec3 outN, ref Vec3 outAlb
) {
    Vec3 oc = ro - c;
    float b = dot3(oc, rd);
    float cval = dot3(oc, oc) - r * r;
    float disc = b * b - cval;
    if (disc <= 0.0f) return;
    float t = -b - sqrtf_s(disc);
    if (t > 0.1f && t < bestT) {
        bestT = t;
        outP = ro + rd * t;
        outN = norm3(outP - c);
        outAlb = alb;
    }
}

private void hitBox(
    Vec3 ro, Vec3 rd, Vec3 bmin, Vec3 bmax, Vec3 alb,
    ref float bestT, ref Vec3 outP, ref Vec3 outN, ref Vec3 outAlb
) {
    float tmin = 0.1f;
    float tmax = bestT;
    int hitAxis = -1;
    float hitSign = 1.0f;

    float[3] rO = [ro.x, ro.y, ro.z];
    float[3] rD = [rd.x, rd.y, rd.z];
    float[3] mn = [bmin.x, bmin.y, bmin.z];
    float[3] mx = [bmax.x, bmax.y, bmax.z];

    for (int a = 0; a < 3; a++) {
        if (rD[a] > -1e-8f && rD[a] < 1e-8f) {
            if (rO[a] < mn[a] || rO[a] > mx[a]) return;
        } else {
            float inv = 1.0f / rD[a];
            float t0 = (mn[a] - rO[a]) * inv;
            float t1 = (mx[a] - rO[a]) * inv;
            float sgn = -1.0f;
            if (t0 > t1) {
                float tmp = t0; t0 = t1; t1 = tmp;
                sgn = 1.0f;
            }
            if (t0 > tmin) {
                tmin = t0;
                hitAxis = a;
                hitSign = sgn;
            }
            if (t1 < tmax) tmax = t1;
            if (tmin > tmax) return;
        }
    }

    if (hitAxis >= 0 && tmin < bestT) {
        bestT = tmin;
        outP = ro + rd * tmin;
        Vec3 n = Vec3(0.0f, 0.0f, 0.0f);
        if (hitAxis == 0) n.x = hitSign;
        else if (hitAxis == 1) n.y = hitSign;
        else n.z = hitSign;
        outN = n;
        outAlb = alb;
    }
}

GBuffer renderSceneGBuffer() {
    size_t nPix = VIEW_W * VIEW_H;
    GBuffer gb;
    gb.posX = cast(float*)glorp_malloc(float.sizeof * nPix);
    gb.posY = cast(float*)glorp_malloc(float.sizeof * nPix);
    gb.posZ = cast(float*)glorp_malloc(float.sizeof * nPix);
    gb.normX = cast(float*)glorp_malloc(float.sizeof * nPix);
    gb.normY = cast(float*)glorp_malloc(float.sizeof * nPix);
    gb.normZ = cast(float*)glorp_malloc(float.sizeof * nPix);
    gb.albedo = cast(Vec3*)glorp_malloc(Vec3.sizeof * nPix);
    gb.valid = cast(ubyte*)glorp_malloc(ubyte.sizeof * nPix);

    Vec3 camPos = Vec3(0.0f, 2.35f, 4.6f);
    Vec3 camTarget = Vec3(0.0f, 0.55f, -0.5f);
    Vec3 fwd = norm3(camTarget - camPos);
    Vec3 right = norm3(cross3(fwd, Vec3(0.0f, 1.0f, 0.0f)));
    Vec3 up = cross3(right, fwd);
    gb.tanHalfFov = cast(float)tan(0.5 * 52.0 * 3.14159265358979323846 / 180.0);
    gb.aspect = cast(float)VIEW_W / cast(float)VIEW_H;

    for (uint py = 0; py < VIEW_H; py++) {
        float ndcY = 1.0f - 2.0f * (cast(float)py + 0.5f) / cast(float)VIEW_H;
        for (uint px = 0; px < VIEW_W; px++) {
            float ndcX = 2.0f * (cast(float)px + 0.5f) / cast(float)VIEW_W - 1.0f;
            Vec3 rd = norm3(fwd + right * (ndcX * gb.aspect * gb.tanHalfFov) + up * (ndcY * gb.tanHalfFov));

            float bestT = 80.0f;
            Vec3 wp = Vec3(0, 0, 0), wn = Vec3(0, 1, 0), alb = Vec3(0.6f, 0.6f, 0.6f);

            // Floor + corner walls to create deep crease/corner AO
            hitPlane(camPos, rd, Vec3(0.0f, 0.0f, 0.0f), Vec3(0.0f, 1.0f, 0.0f), Vec3(0.72f, 0.70f, 0.68f), bestT, wp, wn, alb);
            hitBox(camPos, rd, Vec3(-4.2f, 0.0f, -2.6f), Vec3(4.2f, 3.2f, -2.2f), Vec3(0.76f, 0.74f, 0.72f), bestT, wp, wn, alb);
            hitBox(camPos, rd, Vec3(-3.8f, 0.0f, -2.2f), Vec3(-3.4f, 2.8f, 2.2f), Vec3(0.78f, 0.42f, 0.36f), bestT, wp, wn, alb);

            // Stepped plinths & recessed architectural niche
            hitBox(camPos, rd, Vec3(-1.4f, 0.0f, -2.2f), Vec3(1.4f, 0.45f, 0.2f), Vec3(0.64f, 0.66f, 0.70f), bestT, wp, wn, alb);
            hitBox(camPos, rd, Vec3(-0.7f, 0.45f, -2.2f), Vec3(0.7f, 1.15f, -0.6f), Vec3(0.58f, 0.62f, 0.68f), bestT, wp, wn, alb);

            // Ribbed pillars creating tight contact cavities
            for (int r = 0; r < 4; r++) {
                float rx = -2.4f + cast(float)r * 0.65f;
                hitBox(camPos, rd, Vec3(rx, 0.0f, 0.6f), Vec3(rx + 0.35f, 1.25f, 1.2f), Vec3(0.66f, 0.70f, 0.64f), bestT, wp, wn, alb);
            }

            // Spheres resting on ground & plinth for crisp contact occlusion
            hitSphere(camPos, rd, Vec3(1.35f, 0.65f, 0.75f), 0.65f, Vec3(0.86f, 0.68f, 0.34f), bestT, wp, wn, alb);
            hitSphere(camPos, rd, Vec3(0.00f, 1.70f, -1.35f), 0.55f, Vec3(0.32f, 0.72f, 0.86f), bestT, wp, wn, alb);
            hitSphere(camPos, rd, Vec3(-1.85f, 0.50f, -0.85f), 0.50f, Vec3(0.82f, 0.42f, 0.54f), bestT, wp, wn, alb);

            size_t idx = py * VIEW_W + px;
            if (bestT < 79.0f) {
                Vec3 rel = wp - camPos;
                // View space: +X right, +Y up, -Z forward (store positive depth in posZ)
                gb.posX[idx] = dot3(rel, right);
                gb.posY[idx] = dot3(rel, up);
                gb.posZ[idx] = dot3(rel, fwd);
                gb.normX[idx] = dot3(wn, right);
                gb.normY[idx] = dot3(wn, up);
                gb.normZ[idx] = -dot3(wn, fwd);
                gb.albedo[idx] = alb;
                gb.valid[idx] = 1;
            } else {
                gb.posX[idx] = 0.0f;
                gb.posY[idx] = 0.0f;
                gb.posZ[idx] = 80.0f;
                gb.normX[idx] = 0.0f;
                gb.normY[idx] = 1.0f;
                gb.normZ[idx] = 0.0f;
                gb.albedo[idx] = Vec3(0.24f, 0.34f, 0.52f);
                gb.valid[idx] = 0;
            }
        }
    }
    return gb;
}
