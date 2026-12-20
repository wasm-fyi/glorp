module cip;

import core.simd;
import grid;

extern(C) @nogc nothrow:
extern(C) void* memcpy(void* dst, const void* src, size_t n);

private float4 makeFloat4(float a, float b, float c, float d) {
    float4 v;
    v.array[0] = a;
    v.array[1] = b;
    v.array[2] = c;
    v.array[3] = d;
    return v;
}

/// 2D Constrained Interpolation Profile (CIP) advection step (Yabe & Aoki 1991).
/// Evaluates the 10-term 2D cubic Hermite interpolant using upstream values & gradients,
/// then applies non-advective velocity-gradient coupling in SIMD128.
void stepCIP2D(CIPGrid* g, float dt) {
    enum uint MASK = N - 1;
    enum float INV_DX2 = INV_DX * INV_DX;
    enum float INV_DX3 = INV_DX2 * INV_DX;

    // 1. Advective phase: 2D cubic Hermite interpolation of f, gx, gy
    for (uint j = 0; j < N; j++) {
        uint row = j * N;
        for (uint i = 0; i < N; i++) {
            uint idx = row + i;
            float uij = g.u[idx];
            float vij = g.v[idx];

            int iSign = (uij >= 0.0f) ? -1 : 1;
            int jSign = (vij >= 0.0f) ? -1 : 1;

            uint iu = (i + cast(uint)iSign) & MASK;
            uint ju = (j + cast(uint)jSign) & MASK;

            float dx = (iSign < 0) ? -DX : DX;
            float dy = (jSign < 0) ? -DX : DX;
            float invDx = (iSign < 0) ? -INV_DX : INV_DX;
            float invDy = (jSign < 0) ? -INV_DX : INV_DX;
            float invDx2 = INV_DX2;
            float invDy2 = INV_DX2;
            float invDx3 = (iSign < 0) ? -INV_DX3 : INV_DX3;
            float invDy3 = (jSign < 0) ? -INV_DX3 : INV_DX3;

            uint idx10 = row + iu;
            uint idx01 = ju * N + i;
            uint idx11 = ju * N + iu;

            float f00 = g.f[idx];
            float f10 = g.f[idx10];
            float f01 = g.f[idx01];
            float f11 = g.f[idx11];

            float gx00 = g.gx[idx];
            float gx10 = g.gx[idx10];
            float gx01 = g.gx[idx01];

            float gy00 = g.gy[idx];
            float gy10 = g.gy[idx10];
            float gy01 = g.gy[idx01];

            // 1D cubic Hermite coefficients along x and y
            float a30 = (gx10 + gx00) * invDx2 + 2.0f * (f00 - f10) * invDx3;
            float a20 = (3.0f * (f10 - f00) * invDx - 2.0f * gx00 - gx10) * invDx;

            float a03 = (gy01 + gy00) * invDy2 + 2.0f * (f00 - f01) * invDy3;
            float a02 = (3.0f * (f01 - f00) * invDy - 2.0f * gy00 - gy01) * invDy;

            // Cross-derivative coupling terms (2D tensor product Hermite)
            float A = f00 - f10 - f01 + f11;
            float B = gx01 - gx00;
            float C = gy10 - gy00;

            float invDxDy = invDx * invDy;
            float a11 = (B * dx + C * dy - A) * invDxDy;
            float a21 = (A - B * dx) * (invDx2 * invDy);
            float a12 = (A - C * dy) * (invDx * invDy2);

            // Departure displacement from cell (i, j)
            float xi = clampF(-uij * dt, -DX, DX);
            float eta = clampF(-vij * dt, -DX, DX);

            float fVal = ((a30 * xi + a21 * eta + a20) * xi + a11 * eta + gx00) * xi
                       + ((a03 * eta + a12 * xi + a02) * eta + gy00) * eta
                       + f00;

            float gxVal = (3.0f * a30 * xi + 2.0f * a21 * eta + 2.0f * a20) * xi
                        + (a12 * eta + a11) * eta + gx00;

            float gyVal = (3.0f * a03 * eta + 2.0f * a12 * xi + 2.0f * a02) * eta
                        + (a21 * xi + a11) * xi + gy00;

            g.fNext[idx] = fVal;
            g.gxNext[idx] = gxVal;
            g.gyNext[idx] = gyVal;
        }
    }

    // 2. Non-advective phase: velocity-gradient deformation of gx, gy (SIMD128 4-wide)
    // d(gx)/dt = -gx * du/dx - gy * dv/dx
    // d(gy)/dt = -gx * du/dy - gy * dv/dy
    float halfInvDxDt = 0.5f * INV_DX * dt;
    float4 vScale = halfInvDxDt;

    for (uint j = 0; j < N; j++) {
        uint jm = (j - 1) & MASK;
        uint jp = (j + 1) & MASK;
        uint row = j * N;
        uint rowM = jm * N;
        uint rowP = jp * N;

        for (uint i = 0; i < N; i += 4) {
            uint idx = row + i;
            float4 gxV = *cast(float4*)(&g.gxNext[idx]);
            float4 gyV = *cast(float4*)(&g.gyNext[idx]);

            // Periodic x-neighbors for 4 lanes
            float4 uRight = makeFloat4(
                g.u[row + ((i + 1) & MASK)],
                g.u[row + ((i + 2) & MASK)],
                g.u[row + ((i + 3) & MASK)],
                g.u[row + ((i + 4) & MASK)]
            );
            float4 uLeft = makeFloat4(
                g.u[row + ((i - 1) & MASK)],
                g.u[row + i],
                g.u[row + i + 1],
                g.u[row + i + 2]
            );
            float4 vRight = makeFloat4(
                g.v[row + ((i + 1) & MASK)],
                g.v[row + ((i + 2) & MASK)],
                g.v[row + ((i + 3) & MASK)],
                g.v[row + ((i + 4) & MASK)]
            );
            float4 vLeft = makeFloat4(
                g.v[row + ((i - 1) & MASK)],
                g.v[row + i],
                g.v[row + i + 1],
                g.v[row + i + 2]
            );

            float4 uUp = *cast(float4*)(&g.u[rowP + i]);
            float4 uDn = *cast(float4*)(&g.u[rowM + i]);
            float4 vUp = *cast(float4*)(&g.v[rowP + i]);
            float4 vDn = *cast(float4*)(&g.v[rowM + i]);

            float4 dudxDt = (uRight - uLeft) * vScale;
            float4 dvdxDt = (vRight - vLeft) * vScale;
            float4 dudyDt = (uUp - uDn) * vScale;
            float4 dvdyDt = (vUp - vDn) * vScale;

            float4 gxOut = gxV - gxV * dudxDt - gyV * dvdxDt;
            float4 gyOut = gyV - gxV * dudyDt - gyV * dvdyDt;

            *cast(float4*)(&g.gx[idx]) = gxOut;
            *cast(float4*)(&g.gy[idx]) = gyOut;
        }
    }

    // Bulk-memory copy of scalar field fNext -> f
    memcpy(g.f.ptr, g.fNext.ptr, CELLS * float.sizeof);
}
