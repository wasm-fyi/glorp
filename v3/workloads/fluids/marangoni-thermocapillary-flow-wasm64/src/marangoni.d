module marangoni;

import core.stdc.string : memcpy, memset;

extern(C) @nogc nothrow:

enum int NX = 24;
enum int NY = 24;
enum int NZ = 8;
enum int NCELLS = NX * NY * NZ;

alias Float4 = __vector(float[4]);

struct MarangoniState {
    float[NCELLS] u = 0.0f;
    float[NCELLS] v = 0.0f;
    float[NCELLS] w = 0.0f;
    float[NCELLS] u_tmp = 0.0f;
    float[NCELLS] v_tmp = 0.0f;
    float[NCELLS] w_tmp = 0.0f;
    float[NCELLS] temp = 0.0f;
    float[NCELLS] temp_tmp = 0.0f;
    float[NCELLS] div = 0.0f;
    float[NCELLS] press = 0.0f;
}

struct CellMetrics {
    float surface_ke;
    float mean_temp;
    float nusselt;
    float max_surface_u;
}

private int idx3(int x, int y, int z) pure nothrow @nogc {
    int wx = (x + NX) % NX;
    int wy = (y + NY) % NY;
    return (z * NY + wy) * NX + wx;
}

private float fastSin(float x) pure nothrow @nogc {
    // Reduce to [-pi, pi]
    enum float PI = 3.1415926535f;
    enum float TWO_PI = 6.283185307f;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    float x2 = x * x;
    return x * (1.0f - x2 * (1.0f / 6.0f - x2 * (1.0f / 120.0f - x2 * (1.0f / 5040.0f))));
}

private float fastCos(float x) pure nothrow @nogc {
    return fastSin(x + 1.570796327f);
}

private float fastSqrt(float x) pure nothrow @nogc {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 6; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

private float clampf(float v, float lo, float hi) pure nothrow @nogc {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

private float sampleTrilinear(const float* f, float x, float y, float z) pure nothrow @nogc {
    // Periodic in X, Y; clamped in Z
    while (x < 0.0f) x += cast(float)NX;
    while (x >= cast(float)NX) x -= cast(float)NX;
    while (y < 0.0f) y += cast(float)NY;
    while (y >= cast(float)NY) y -= cast(float)NY;
    float cz = clampf(z, 0.0f, cast(float)(NZ - 1) - 0.0001f);

    int x0 = cast(int)x;
    int y0 = cast(int)y;
    int z0 = cast(int)cz;
    int x1 = (x0 + 1) % NX;
    int y1 = (y0 + 1) % NY;
    int z1 = z0 + 1;
    if (z1 >= NZ) z1 = NZ - 1;

    float tx = x - cast(float)x0;
    float ty = y - cast(float)y0;
    float tz = cz - cast(float)z0;

    float c000 = f[(z0 * NY + y0) * NX + x0];
    float c100 = f[(z0 * NY + y0) * NX + x1];
    float c010 = f[(z0 * NY + y1) * NX + x0];
    float c110 = f[(z0 * NY + y1) * NX + x1];
    float c001 = f[(z1 * NY + y0) * NX + x0];
    float c101 = f[(z1 * NY + y0) * NX + x1];
    float c011 = f[(z1 * NY + y1) * NX + x0];
    float c111 = f[(z1 * NY + y1) * NX + x1];

    float c00 = c000 + tx * (c100 - c000);
    float c10 = c010 + tx * (c110 - c010);
    float c01 = c001 + tx * (c101 - c001);
    float c11 = c011 + tx * (c111 - c011);

    float c0 = c00 + ty * (c10 - c00);
    float c1 = c01 + ty * (c11 - c01);
    return c0 + tz * (c1 - c0);
}

alias AdvectKernel = float function(const float*, float, float, float) pure nothrow @nogc;

void initMarangoni(MarangoniState* s) {
    memset(s, 0, MarangoniState.sizeof);

    ulong rng = 0x4D4152414E473031UL;
    enum float TWO_PI = 6.283185307f;

    for (int z = 0; z < NZ; z++) {
        float fz = cast(float)z / cast(float)(NZ - 1);
        float baseT = 1.0f - 0.65f * fz;
        for (int y = 0; y < NY; y++) {
            float ky = TWO_PI * cast(float)y / cast(float)NY;
            for (int x = 0; x < NX; x++) {
                float kx = TWO_PI * cast(float)x / cast(float)NX;
                rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
                float noise = (cast(float)(rng & 0xFFFFU) / 65535.0f - 0.5f) * 0.03f;
                // Hexagonal Benard-Marangoni mode perturbation (3 wavevectors at 120 deg)
                float hex = fastCos(2.0f * kx) + fastCos(kx + 1.732f * ky) + fastCos(kx - 1.732f * ky);
                float t = baseT + 0.045f * hex * fastSin(3.14159265f * fz) + noise;
                if (z == 0) t = 1.0f;
                s.temp[(z * NY + y) * NX + x] = clampf(t, 0.0f, 1.0f);
            }
        }
    }
}

private void applyMomentumDiffusionAndMarangoni(MarangoniState* s, float dt) {
    enum float NU = 0.085f;
    enum float RA_BUOY = 0.14f;
    enum float MA_STRESS = 0.42f; // Thermocapillary coupling: d(u)/dz = -Ma * dT/dx

    // Diffuse & force interior velocities
    for (int z = 1; z < NZ; z++) {
        int zm = z - 1;
        int zp = (z + 1 < NZ) ? z + 1 : z; // free-slip / zero-normal-flux base
        for (int y = 0; y < NY; y++) {
            int ym = (y == 0) ? NY - 1 : y - 1;
            int yp = (y + 1 == NY) ? 0 : y + 1;
            for (int x = 0; x < NX; x++) {
                int xm = (x == 0) ? NX - 1 : x - 1;
                int xp = (x + 1 == NX) ? 0 : x + 1;
                int c = (z * NY + y) * NX + x;

                float lapU = s.u[(z * NY + y) * NX + xm] + s.u[(z * NY + y) * NX + xp]
                           + s.u[(z * NY + ym) * NX + x] + s.u[(z * NY + yp) * NX + x]
                           + s.u[(zm * NY + y) * NX + x] + s.u[(zp * NY + y) * NX + x]
                           - 6.0f * s.u[c];

                float lapV = s.v[(z * NY + y) * NX + xm] + s.v[(z * NY + y) * NX + xp]
                           + s.v[(z * NY + ym) * NX + x] + s.v[(z * NY + yp) * NX + x]
                           + s.v[(zm * NY + y) * NX + x] + s.v[(zp * NY + y) * NX + x]
                           - 6.0f * s.v[c];

                float uNew = s.u[c] + dt * NU * lapU;
                float vNew = s.v[c] + dt * NU * lapV;

                if (z == NZ - 1) {
                    // Free-surface Marangoni tangential stress driven by -grad_xy(T):
                    // Fluid is pulled from hot regions (low surface tension) toward cold regions (high surface tension)
                    float dTdx = 0.5f * (s.temp[(z * NY + y) * NX + xp] - s.temp[(z * NY + y) * NX + xm]);
                    float dTdy = 0.5f * (s.temp[(z * NY + yp) * NX + x] - s.temp[(z * NY + ym) * NX + x]);
                    uNew -= dt * MA_STRESS * dTdx;
                    vNew -= dt * MA_STRESS * dTdy;
                    s.w_tmp[c] = 0.0f; // rigid-lid flat free surface w = 0
                } else {
                    float lapW = s.w[(z * NY + y) * NX + xm] + s.w[(z * NY + y) * NX + xp]
                               + s.w[(z * NY + ym) * NX + x] + s.w[(z * NY + yp) * NX + x]
                               + s.w[(zm * NY + y) * NX + x] + s.w[(zp * NY + y) * NX + x]
                               - 6.0f * s.w[c];
                    float buoy = RA_BUOY * (s.temp[c] - 0.55f);
                    s.w_tmp[c] = clampf(s.w[c] + dt * (NU * lapW + buoy), -0.8f, 0.8f);
                }

                s.u_tmp[c] = clampf(uNew, -0.8f, 0.8f);
                s.v_tmp[c] = clampf(vNew, -0.8f, 0.8f);
            }
        }
    }

    // Bottom wall z = 0: no-slip (u = v = w = 0)
    memset(s.u_tmp.ptr, 0, NX * NY * float.sizeof);
    memset(s.v_tmp.ptr, 0, NX * NY * float.sizeof);
    memset(s.w_tmp.ptr, 0, NX * NY * float.sizeof);

    memcpy(s.u.ptr, s.u_tmp.ptr, NCELLS * float.sizeof);
    memcpy(s.v.ptr, s.v_tmp.ptr, NCELLS * float.sizeof);
    memcpy(s.w.ptr, s.w_tmp.ptr, NCELLS * float.sizeof);
}

private void advectField(const float* src, float* dst, const MarangoniState* s, float dt, AdvectKernel sampler) {
    for (int z = 1; z < NZ; z++) {
        for (int y = 0; y < NY; y++) {
            for (int x = 0; x < NX; x++) {
                int c = (z * NY + y) * NX + x;
                float px = cast(float)x - dt * s.u[c];
                float py = cast(float)y - dt * s.v[c];
                float pz = cast(float)z - dt * s.w[c];
                dst[c] = sampler(src, px, py, pz);
            }
        }
    }
}

private void projectPressure(MarangoniState* s) {
    for (int z = 1; z < NZ; z++) {
        int zm = z - 1;
        int zp = (z + 1 < NZ) ? z + 1 : z;
        for (int y = 0; y < NY; y++) {
            int ym = (y == 0) ? NY - 1 : y - 1;
            int yp = (y + 1 == NY) ? 0 : y + 1;
            for (int x = 0; x < NX; x++) {
                int xm = (x == 0) ? NX - 1 : x - 1;
                int xp = (x + 1 == NX) ? 0 : x + 1;
                int c = (z * NY + y) * NX + x;
                float du = 0.5f * (s.u[(z * NY + y) * NX + xp] - s.u[(z * NY + y) * NX + xm]);
                float dv = 0.5f * (s.v[(z * NY + yp) * NX + x] - s.v[(z * NY + ym) * NX + x]);
                float dw = (z == NZ - 1)
                    ? -s.w[(zm * NY + y) * NX + x]
                    : 0.5f * (s.w[(zp * NY + y) * NX + x] - s.w[(zm * NY + y) * NX + x]);
                s.div[c] = -(du + dv + dw);
                s.press[c] = 0.0f;
            }
        }
    }

    // 14 Red-Black SOR iterations on 3D pressure Poisson
    enum float OMEGA = 1.35f;
    enum float INV6 = 1.0f / 6.0f;
    for (int it = 0; it < 14; it++) {
        for (int color = 0; color < 2; color++) {
            for (int z = 1; z < NZ; z++) {
                int zm = z - 1;
                int zp = (z + 1 < NZ) ? z + 1 : z;
                for (int y = 0; y < NY; y++) {
                    int ym = (y == 0) ? NY - 1 : y - 1;
                    int yp = (y + 1 == NY) ? 0 : y + 1;
                    int startX = (y + z + color) & 1;
                    for (int x = startX; x < NX; x += 2) {
                        int xm = (x == 0) ? NX - 1 : x - 1;
                        int xp = (x + 1 == NX) ? 0 : x + 1;
                        int c = (z * NY + y) * NX + x;
                        float pSum = s.press[(z * NY + y) * NX + xm] + s.press[(z * NY + y) * NX + xp]
                                   + s.press[(z * NY + ym) * NX + x] + s.press[(z * NY + yp) * NX + x]
                                   + s.press[(zm * NY + y) * NX + x] + s.press[(zp * NY + y) * NX + x];
                        float gs = (s.div[c] + pSum) * INV6;
                        s.press[c] = s.press[c] + OMEGA * (gs - s.press[c]);
                    }
                }
            }
        }
    }

    for (int z = 1; z < NZ; z++) {
        int zm = z - 1;
        int zp = (z + 1 < NZ) ? z + 1 : z;
        for (int y = 0; y < NY; y++) {
            int ym = (y == 0) ? NY - 1 : y - 1;
            int yp = (y + 1 == NY) ? 0 : y + 1;
            for (int x = 0; x < NX; x++) {
                int xm = (x == 0) ? NX - 1 : x - 1;
                int xp = (x + 1 == NX) ? 0 : x + 1;
                int c = (z * NY + y) * NX + x;
                s.u[c] -= 0.5f * (s.press[(z * NY + y) * NX + xp] - s.press[(z * NY + y) * NX + xm]);
                s.v[c] -= 0.5f * (s.press[(z * NY + yp) * NX + x] - s.press[(z * NY + ym) * NX + x]);
                if (z < NZ - 1) {
                    s.w[c] -= 0.5f * (s.press[(zp * NY + y) * NX + x] - s.press[(zm * NY + y) * NX + x]);
                } else {
                    s.w[c] = 0.0f;
                }
            }
        }
    }
}

private void stepTemperature(MarangoniState* s, float dt, AdvectKernel sampler) {
    enum float ALPHA = 0.075f;
    enum float BIOT = 0.45f;
    enum float T_AMB = 0.15f;

    advectField(s.temp.ptr, s.temp_tmp.ptr, s, dt, sampler);
    // Keep heated bottom boundary T = 1.0
    for (int i = 0; i < NX * NY; i++) {
        s.temp_tmp[i] = 1.0f;
    }

    for (int z = 1; z < NZ; z++) {
        int zm = z - 1;
        for (int y = 0; y < NY; y++) {
            int ym = (y == 0) ? NY - 1 : y - 1;
            int yp = (y + 1 == NY) ? 0 : y + 1;
            for (int x = 0; x < NX; x++) {
                int xm = (x == 0) ? NX - 1 : x - 1;
                int xp = (x + 1 == NX) ? 0 : x + 1;
                int c = (z * NY + y) * NX + x;
                float tTop = (z == NZ - 1)
                    ? (s.temp_tmp[c] - BIOT * (s.temp_tmp[c] - T_AMB))
                    : s.temp_tmp[((z + 1) * NY + y) * NX + x];
                float lapT = s.temp_tmp[(z * NY + y) * NX + xm] + s.temp_tmp[(z * NY + y) * NX + xp]
                           + s.temp_tmp[(z * NY + ym) * NX + x] + s.temp_tmp[(z * NY + yp) * NX + x]
                           + s.temp_tmp[(zm * NY + y) * NX + x] + tTop
                           - 6.0f * s.temp_tmp[c];
                s.temp[c] = clampf(s.temp_tmp[c] + dt * ALPHA * lapT, 0.0f, 1.0f);
            }
        }
    }
}

void stepMarangoni(MarangoniState* s, int steps, float dt) {
    AdvectKernel kernel = &sampleTrilinear;
    for (int step = 0; step < steps; step++) {
        applyMomentumDiffusionAndMarangoni(s, dt);

        advectField(s.u.ptr, s.u_tmp.ptr, s, dt, kernel);
        advectField(s.v.ptr, s.v_tmp.ptr, s, dt, kernel);
        advectField(s.w.ptr, s.w_tmp.ptr, s, dt, kernel);

        // SIMD128 velocity blend / copy using Float4 vectors
        int vecCount = NCELLS / 4;
        Float4* vu = cast(Float4*)s.u.ptr;
        Float4* vv = cast(Float4*)s.v.ptr;
        Float4* vw = cast(Float4*)s.w.ptr;
        const Float4* vut = cast(const Float4*)s.u_tmp.ptr;
        const Float4* vvt = cast(const Float4*)s.v_tmp.ptr;
        const Float4* vwt = cast(const Float4*)s.w_tmp.ptr;
        for (int i = 0; i < vecCount; i++) {
            vu[i] = vut[i];
            vv[i] = vvt[i];
            vw[i] = vwt[i];
        }

        projectPressure(s);
        stepTemperature(s, dt, kernel);
    }
}

CellMetrics measureMarangoni(const MarangoniState* s) {
    CellMetrics m;
    m.surface_ke = 0.0f;
    m.mean_temp = 0.0f;
    m.nusselt = 0.0f;
    m.max_surface_u = 0.0f;

    float sumT = 0.0f;
    for (int i = 0; i < NCELLS; i++) {
        sumT += s.temp[i];
    }
    m.mean_temp = sumT / cast(float)NCELLS;

    int topZ = NZ - 1;
    float surfT = 0.0f;
    for (int y = 0; y < NY; y++) {
        for (int x = 0; x < NX; x++) {
            int c = (topZ * NY + y) * NX + x;
            float u = s.u[c];
            float v = s.v[c];
            float spd2 = u * u + v * v;
            m.surface_ke += 0.5f * spd2;
            float spd = fastSqrt(spd2);
            if (spd > m.max_surface_u) m.max_surface_u = spd;
            surfT += s.temp[c];
        }
    }
    surfT /= cast(float)(NX * NY);
    m.nusselt = 1.0f + (1.0f - surfT) + m.surface_ke * 0.25f;
    return m;
}
