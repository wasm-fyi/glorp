module mikktspace;

import ldc.intrinsics : llvm_sqrt, llvm_fabs;
import hash_table;

@nogc nothrow:

struct Vec3 {
    float x, y, z;
}

struct Vec2 {
    float u, v;
}

struct Vec4 {
    float x, y, z, w;
}

struct Corner {
    Vec3 pos;
    Vec3 norm;
    Vec2 uv;
}

enum int MAX_TRIS = 1280;
enum int MAX_CORNERS = MAX_TRIS * 3; // 3840

private __gshared Corner[MAX_CORNERS] g_corners = void;
private __gshared Vec3[MAX_CORNERS] g_rawT = void;
private __gshared Vec3[MAX_CORNERS] g_rawB = void;
private __gshared float[MAX_CORNERS] g_angles = void;
private __gshared int[MAX_CORNERS] g_groupIds = void;
private __gshared int[MAX_CORNERS] g_signFlags = void;
private __gshared Vec3[MAX_CORNERS] g_groupT = void;
private __gshared Vec3[MAX_CORNERS] g_groupB = void;
private __gshared Vec4[MAX_CORNERS] g_outTangents = void;
private __gshared CornerHashTable g_cornerTable = void;
private __gshared EdgeHashTable g_edgeTable = void;

pragma(inline, true) float fsqrt(float x) {
    return x <= 0.0f ? 0.0f : llvm_sqrt(x);
}

pragma(inline, true) float ffabs(float x) {
    return llvm_fabs(x);
}

Vec3 vsub(Vec3 a, Vec3 b) {
    return Vec3(a.x - b.x, a.y - b.y, a.z - b.z);
}

Vec3 vadd(Vec3 a, Vec3 b) {
    return Vec3(a.x + b.x, a.y + b.y, a.z + b.z);
}

Vec3 vscale(Vec3 a, float s) {
    return Vec3(a.x * s, a.y * s, a.z * s);
}

float vdot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

Vec3 vcross(Vec3 a, Vec3 b) {
    return Vec3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

float vlen(Vec3 a) {
    return fsqrt(vdot(a, a));
}

Vec3 vnorm(Vec3 a) {
    float l = vlen(a);
    if (l <= 1e-12f) return Vec3(0.0f, 0.0f, 0.0f);
    float inv = 1.0f / l;
    return Vec3(a.x * inv, a.y * inv, a.z * inv);
}

// Pure deterministic polynomial sin/cos & atan2 for procedural meshes and corner angles
private float sinPoly(float x) {
    enum float PI = 3.14159265358979323846f;
    enum float TWO_PI = 6.28318530717958647692f;
    int k = cast(int)(x / TWO_PI);
    x -= cast(float)k * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    if (x > PI * 0.5f) x = PI - x;
    else if (x < -PI * 0.5f) x = -PI - x;
    float x2 = x * x;
    float term = x;
    float sum = x;
    for (int i = 1; i <= 6; i++) {
        term *= -x2 / cast(float)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sum;
}

private float cosPoly(float x) {
    return sinPoly(x + 1.5707963267948966f);
}

private float atanPoly(float x) {
    bool neg = false;
    bool inv = false;
    if (x < 0.0f) { neg = true; x = -x; }
    if (x > 1.0f) { inv = true; x = 1.0f / x; }
    bool shifted = false;
    if (x > 0.26794919f) {
        x = (1.73205081f * x - 1.0f) / (1.73205081f + x);
        shifted = true;
    }
    float x2 = x * x;
    float term = x;
    float sum = x;
    for (int k = 1; k <= 8; k++) {
        term *= -x2;
        sum += term / cast(float)(2 * k + 1);
    }
    if (shifted) sum += 0.5235987756f;
    if (inv) sum = 1.5707963268f - sum;
    return neg ? -sum : sum;
}

private float atan2Poly(float y, float x) {
    enum float PI = 3.14159265358979323846f;
    if (x > 0.0f) return atanPoly(y / x);
    if (x < 0.0f && y >= 0.0f) return atanPoly(y / x) + PI;
    if (x < 0.0f && y < 0.0f) return atanPoly(y / x) - PI;
    if (y > 0.0f) return PI * 0.5f;
    if (y < 0.0f) return -PI * 0.5f;
    return 0.0f;
}

private float cornerAngle(Vec3 p0, Vec3 p1, Vec3 p2) {
    Vec3 e1 = vsub(p1, p0);
    Vec3 e2 = vsub(p2, p0);
    float s = vlen(vcross(e1, e2));
    float c = vdot(e1, e2);
    return atan2Poly(s, c);
}

private Vec3 fallbackTangent(Vec3 n) {
    Vec3 up = ffabs(n.z) < 0.999f ? Vec3(0.0f, 0.0f, 1.0f) : Vec3(1.0f, 0.0f, 0.0f);
    return vnorm(vcross(up, n));
}

struct MeshStats {
    int numCorners;
    int numGroups;
    int sharedEdges;
    int orthoChecksPassed;
    ulong checksum;
}

MeshStats runMikkTSpace(int numTris) {
    int numCorners = numTris * 3;
    g_cornerTable.reset();
    g_edgeTable.reset();

    // Pass 1: Compute per-face raw T/B vectors, orientation sign, and corner angles
    for (int t = 0; t < numTris; t++) {
        int i0 = t * 3;
        int i1 = i0 + 1;
        int i2 = i0 + 2;

        Vec3 p0 = g_corners[i0].pos;
        Vec3 p1 = g_corners[i1].pos;
        Vec3 p2 = g_corners[i2].pos;
        Vec2 uv0 = g_corners[i0].uv;
        Vec2 uv1 = g_corners[i1].uv;
        Vec2 uv2 = g_corners[i2].uv;

        Vec3 dP1 = vsub(p1, p0);
        Vec3 dP2 = vsub(p2, p0);
        float du1 = uv1.u - uv0.u;
        float dv1 = uv1.v - uv0.v;
        float du2 = uv2.u - uv0.u;
        float dv2 = uv2.v - uv0.v;

        float det = du1 * dv2 - dv1 * du2;
        int signFlag = det < 0.0f ? -1 : 1;

        Vec3 rawT = Vec3(0.0f, 0.0f, 0.0f);
        Vec3 rawB = Vec3(0.0f, 0.0f, 0.0f);
        if (ffabs(det) > 1e-12f) {
            float invDet = 1.0f / det;
            rawT = vnorm(vscale(vsub(vscale(dP1, dv2), vscale(dP2, dv1)), invDet));
            rawB = vnorm(vscale(vsub(vscale(dP2, du1), vscale(dP1, du2)), invDet));
        }

        // Preserve sign by flipping rawT/rawB relative to winding sign if det < 0
        if (signFlag < 0) {
            rawT = vscale(rawT, -1.0f);
            rawB = vscale(rawB, -1.0f);
        }

        g_angles[i0] = cornerAngle(p0, p1, p2);
        g_angles[i1] = cornerAngle(p1, p2, p0);
        g_angles[i2] = cornerAngle(p2, p0, p1);

        for (int k = 0; k < 3; k++) {
            int ci = i0 + k;
            g_rawT[ci] = rawT;
            g_rawB[ci] = rawB;
            g_signFlags[ci] = signFlag;
        }

        // Record edges in edge equivalence hash table
        for (int e = 0; e < 3; e++) {
            int ca = i0 + e;
            int cb = i0 + ((e + 1) % 3);
            EdgeKey ek = EdgeHashTable.makeOrderedEdge(
                CornerHashTable.floatBits(g_corners[ca].pos.x),
                CornerHashTable.floatBits(g_corners[ca].pos.y),
                CornerHashTable.floatBits(g_corners[ca].pos.z),
                CornerHashTable.floatBits(g_corners[cb].pos.x),
                CornerHashTable.floatBits(g_corners[cb].pos.y),
                CornerHashTable.floatBits(g_corners[cb].pos.z)
            );
            g_edgeTable.recordEdge(ek, ca);
        }
    }

    // Pass 2: Build corner-vertex equivalence classes using hash table
    for (int ci = 0; ci < numCorners; ci++) {
        CornerKey ck = void;
        ck.px = CornerHashTable.floatBits(g_corners[ci].pos.x);
        ck.py = CornerHashTable.floatBits(g_corners[ci].pos.y);
        ck.pz = CornerHashTable.floatBits(g_corners[ci].pos.z);
        ck.nx = CornerHashTable.floatBits(g_corners[ci].norm.x);
        ck.ny = CornerHashTable.floatBits(g_corners[ci].norm.y);
        ck.nz = CornerHashTable.floatBits(g_corners[ci].norm.z);
        ck.u  = CornerHashTable.floatBits(g_corners[ci].uv.u);
        ck.v  = CornerHashTable.floatBits(g_corners[ci].uv.v);
        ck.signFlag = g_signFlags[ci];
        int gid = g_cornerTable.getOrInsertGroup(ck);
        g_groupIds[ci] = gid;
    }

    int numGroups = g_cornerTable.numGroups;
    for (int g = 0; g < numGroups; g++) {
        g_groupT[g] = Vec3(0.0f, 0.0f, 0.0f);
        g_groupB[g] = Vec3(0.0f, 0.0f, 0.0f);
    }

    // Pass 3: Angle-weighted accumulation across equivalence groups
    for (int ci = 0; ci < numCorners; ci++) {
        int gid = g_groupIds[ci];
        if (gid < 0) continue;
        Vec3 n = g_corners[ci].norm;
        // Project raw T and B onto tangent plane of corner normal before accumulation
        Vec3 tProj = vsub(g_rawT[ci], vscale(n, vdot(n, g_rawT[ci])));
        Vec3 bProj = vsub(g_rawB[ci], vscale(n, vdot(n, g_rawB[ci])));
        float tl = vlen(tProj);
        float bl = vlen(bProj);
        float w = g_angles[ci];
        if (tl > 1e-10f) {
            g_groupT[gid] = vadd(g_groupT[gid], vscale(tProj, w / tl));
        }
        if (bl > 1e-10f) {
            g_groupB[gid] = vadd(g_groupB[gid], vscale(bProj, w / bl));
        }
    }

    // Pass 4: Gram-Schmidt orthogonalization & handedness computation
    int orthoPassed = 0;
    ulong h = 14695981039346656037UL;
    for (int ci = 0; ci < numCorners; ci++) {
        int gid = g_groupIds[ci];
        Vec3 n = vnorm(g_corners[ci].norm);
        Vec3 tAcc = gid >= 0 ? g_groupT[gid] : g_rawT[ci];
        Vec3 bAcc = gid >= 0 ? g_groupB[gid] : g_rawB[ci];

        Vec3 tOrtho = vsub(tAcc, vscale(n, vdot(n, tAcc)));
        if (vlen(tOrtho) <= 1e-8f) {
            tOrtho = fallbackTangent(n);
        } else {
            tOrtho = vnorm(tOrtho);
        }

        Vec3 bCross = vcross(n, tOrtho);
        float handedness = (vdot(bCross, bAcc) < 0.0f) ? -1.0f : 1.0f;
        if (g_signFlags[ci] < 0) handedness = -handedness;

        g_outTangents[ci] = Vec4(tOrtho.x, tOrtho.y, tOrtho.z, handedness);

        float ndt = ffabs(vdot(n, tOrtho));
        float tlen = vlen(tOrtho);
        if (ndt < 1e-3f && ffabs(tlen - 1.0f) < 1e-3f) {
            orthoPassed++;
        }

        // Quantize to 1e-4 precision to guarantee cross-engine stability while capturing full tangent geometry
        int qx = cast(int)(tOrtho.x * 10000.0f);
        int qy = cast(int)(tOrtho.y * 10000.0f);
        int qz = cast(int)(tOrtho.z * 10000.0f);
        int qw = handedness < 0.0f ? -1 : 1;
        h ^= cast(ulong)cast(uint)qx; h *= 1099511628211UL;
        h ^= cast(ulong)cast(uint)qy; h *= 1099511628211UL;
        h ^= cast(ulong)cast(uint)qz; h *= 1099511628211UL;
        h ^= cast(ulong)cast(uint)qw; h *= 1099511628211UL;
    }

    MeshStats st = void;
    st.numCorners = numCorners;
    st.numGroups = numGroups;
    st.sharedEdges = g_edgeTable.countSharedEdges();
    st.orthoChecksPassed = orthoPassed;
    st.checksum = h;
    return st;
}

int buildUvSphereMesh(int rings, int sectors) {
    enum float PI = 3.14159265358979323846f;
    int triCount = 0;
    for (int r = 0; r < rings; r++) {
        float v0 = cast(float)r / cast(float)rings;
        float v1 = cast(float)(r + 1) / cast(float)rings;
        float phi0 = v0 * PI;
        float phi1 = v1 * PI;

        for (int s = 0; s < sectors; s++) {
            float u0 = cast(float)s / cast(float)sectors;
            float u1 = cast(float)(s + 1) / cast(float)sectors;
            float th0 = u0 * 2.0f * PI;
            float th1 = u1 * 2.0f * PI;

            Corner makeV(float phi, float th, float u, float v) {
                float sp = sinPoly(phi);
                float cp = cosPoly(phi);
                float st = sinPoly(th);
                float ct = cosPoly(th);
                Vec3 n = Vec3(sp * ct, cp, sp * st);
                return Corner(n, n, Vec2(u, v));
            }

            Corner c00 = makeV(phi0, th0, u0, v0);
            Corner c10 = makeV(phi1, th0, u0, v1);
            Corner c11 = makeV(phi1, th1, u1, v1);
            Corner c01 = makeV(phi0, th1, u1, v0);

            if (r != 0 && triCount < MAX_TRIS) {
                int base = triCount * 3;
                g_corners[base + 0] = c00;
                g_corners[base + 1] = c10;
                g_corners[base + 2] = c01;
                triCount++;
            }
            if (r != rings - 1 && triCount < MAX_TRIS) {
                int base = triCount * 3;
                g_corners[base + 0] = c01;
                g_corners[base + 1] = c10;
                g_corners[base + 2] = c11;
                triCount++;
            }
        }
    }
    return triCount;
}

int buildTwistedTorusMesh(int majorSegs, int minorSegs, float R, float r) {
    enum float TWO_PI = 6.28318530717958647692f;
    int triCount = 0;
    for (int i = 0; i < majorSegs; i++) {
        float u0 = cast(float)i / cast(float)majorSegs;
        float u1 = cast(float)(i + 1) / cast(float)majorSegs;
        float a0 = u0 * TWO_PI;
        float a1 = u1 * TWO_PI;
        for (int j = 0; j < minorSegs; j++) {
            float v0 = cast(float)j / cast(float)minorSegs;
            float v1 = cast(float)(j + 1) / cast(float)minorSegs;
            float b0 = v0 * TWO_PI;
            float b1 = v1 * TWO_PI;

            Corner makeTorus(float a, float b, float u, float v) {
                float twist = b + 0.5f * a;
                float ca = cosPoly(a), sa = sinPoly(a);
                float cb = cosPoly(twist), sb = sinPoly(twist);
                Vec3 pos = Vec3(
                    (R + r * cb) * ca,
                    r * sb,
                    (R + r * cb) * sa
                );
                Vec3 norm = vnorm(Vec3(cb * ca, sb, cb * sa));
                // Mirror UVs on half the torus to stress handedness seam splitting
                float uvU = (u > 0.5f) ? (1.0f - u) : u;
                return Corner(pos, norm, Vec2(uvU * 2.0f, v));
            }

            Corner c00 = makeTorus(a0, b0, u0, v0);
            Corner c10 = makeTorus(a1, b0, u1, v0);
            Corner c11 = makeTorus(a1, b1, u1, v1);
            Corner c01 = makeTorus(a0, b1, u0, v1);

            if (triCount + 2 <= MAX_TRIS) {
                int base0 = triCount * 3;
                g_corners[base0 + 0] = c00;
                g_corners[base0 + 1] = c10;
                g_corners[base0 + 2] = c11;
                triCount++;
                int base1 = triCount * 3;
                g_corners[base1 + 0] = c00;
                g_corners[base1 + 1] = c11;
                g_corners[base1 + 2] = c01;
                triCount++;
            }
        }
    }
    return triCount;
}

int buildTerrainGridMesh(int nx, int nz) {
    int triCount = 0;
    Corner makeGrid(int ix, int iz) {
        float fx = cast(float)ix / cast(float)nx;
        float fz = cast(float)iz / cast(float)nz;
        float x = (fx - 0.5f) * 10.0f;
        float z = (fz - 0.5f) * 10.0f;
        float y = 0.8f * sinPoly(x * 0.9f) * cosPoly(z * 0.7f) + 0.3f * sinPoly((x + z) * 1.4f);
        float dx = 0.8f * 0.9f * cosPoly(x * 0.9f) * cosPoly(z * 0.7f) + 0.3f * 1.4f * cosPoly((x + z) * 1.4f);
        float dz = -0.8f * 0.7f * sinPoly(x * 0.9f) * sinPoly(z * 0.7f) + 0.3f * 1.4f * cosPoly((x + z) * 1.4f);
        Vec3 n = vnorm(Vec3(-dx, 1.0f, -dz));
        return Corner(Vec3(x, y, z), n, Vec2(fx * 4.0f, fz * 4.0f));
    }

    for (int iz = 0; iz < nz; iz++) {
        for (int ix = 0; ix < nx; ix++) {
            Corner c00 = makeGrid(ix, iz);
            Corner c10 = makeGrid(ix + 1, iz);
            Corner c11 = makeGrid(ix + 1, iz + 1);
            Corner c01 = makeGrid(ix, iz + 1);
            if (triCount + 2 <= MAX_TRIS) {
                int b0 = triCount * 3;
                g_corners[b0 + 0] = c00;
                g_corners[b0 + 1] = c01;
                g_corners[b0 + 2] = c11;
                triCount++;
                int b1 = triCount * 3;
                g_corners[b1 + 0] = c00;
                g_corners[b1 + 1] = c11;
                g_corners[b1 + 2] = c10;
                triCount++;
            }
        }
    }
    return triCount;
}
