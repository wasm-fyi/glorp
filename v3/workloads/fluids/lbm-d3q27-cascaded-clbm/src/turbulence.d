module turbulence;

import d3q27;

nothrow @nogc:

// Deterministic polynomial sin/cos so zero libm host imports are needed
private pragma(inline, true)
double fastSin(double x) {
    enum double TWO_PI = 6.28318530717958647692;
    enum double PI = 3.14159265358979323846;
    double k = cast(double)cast(long)(x / TWO_PI);
    double r = x - k * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;
    if (r > 0.5 * PI) r = PI - r;
    else if (r < -0.5 * PI) r = -PI - r;
    const double r2 = r * r;
    return r * (1.0 - r2 * (1.0/6.0 - r2 * (1.0/120.0 - r2 * (1.0/5040.0 - r2 / 362880.0))));
}

private pragma(inline, true)
double fastCos(double x) {
    return fastSin(x + 1.57079632679489661923);
}

/// Initializes a 3D high-Re Taylor-Green vortex field superposed onto channel flow
/// past an immersed sphere + vortex-shedding splitter vane.
void initHighReFlow() {
    enum double TWO_PI = 6.28318530717958647692;
    const double cxSphere = 10.5;
    const double cySphere = 0.5 * cast(double)(NY - 1);
    const double czSphere = 0.5 * cast(double)(NZ - 1);
    const double r2Sphere = 3.6 * 3.6;

    double[Q] feq = void;

    for (size_t z = 0; z < NZ; z++) {
        const double kz = TWO_PI * cast(double)z / cast(double)NZ;
        const double dz = cast(double)z - czSphere;
        for (size_t y = 0; y < NY; y++) {
            const double ky = TWO_PI * cast(double)y / cast(double)NY;
            const double dy = cast(double)y - cySphere;
            for (size_t x = 0; x < NX; x++) {
                const size_t idx = cellIndex(x, y, z);
                const double kx = TWO_PI * cast(double)x / cast(double)NX;
                const double dx = cast(double)x - cxSphere;

                // Immersed sphere + short downstream splitter tab
                const bool inSphere = (dx * dx + dy * dy + dz * dz) <= r2Sphere;
                const bool inVane = (x >= 14 && x <= 16) && (y == NY / 2) && (z >= NZ / 2 - 2 && z <= NZ / 2 + 2);

                if (inSphere || inVane) {
                    cellType[idx] = CELL_SOLID;
                    rhoField[idx] = 1.0;
                    uxField[idx] = 0.0;
                    uyField[idx] = 0.0;
                    uzField[idx] = 0.0;
                    computeEquilibrium(1.0, 0.0, 0.0, 0.0, feq.ptr);
                } else {
                    if (x == 0) cellType[idx] = CELL_INLET;
                    else if (x == NX - 1) cellType[idx] = CELL_OUTLET;
                    else cellType[idx] = CELL_FLUID;

                    // Superpose 3D Taylor-Green vortex modes onto base freestream
                    const double uAmp = 0.045;
                    const double ux = U_INLET + uAmp * fastSin(kx) * fastCos(ky) * fastCos(kz);
                    const double uy = -uAmp * fastCos(kx) * fastSin(ky) * fastCos(kz);
                    const double uz = 0.5 * uAmp * fastSin(ky) * fastSin(kz);
                    const double pPert = (uAmp * uAmp / 16.0) * (fastCos(2.0 * kx) + fastCos(2.0 * ky)) * (fastCos(2.0 * kz) + 2.0);
                    const double rho = 1.0 + 3.0 * pPert;

                    rhoField[idx] = rho;
                    uxField[idx] = ux;
                    uyField[idx] = uy;
                    uzField[idx] = uz;
                    computeEquilibrium(rho, ux, uy, uz, feq.ptr);
                }

                for (size_t q = 0; q < Q; q++) {
                    fA[q][idx] = feq[q];
                    fB[q][idx] = feq[q];
                }
            }
        }
    }

    memForceX = 0.0;
    memForceY = 0.0;
    memForceZ = 0.0;
}

private pragma(inline, true)
ulong mix64(ulong h, ulong v) {
    h ^= v + 0x9E3779B97F4A7C15UL + (h << 6) + (h >> 2);
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9UL;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EBUL;
    return h ^ (h >> 31);
}

private pragma(inline, true)
ulong hashDouble(ulong h, double v) {
    if (v == 0.0) v = 0.0;
    const ulong bits = *cast(ulong*)&v;
    return mix64(h, bits);
}

/// Computes 3D turbulence diagnostics: kinetic energy, enstrophy (||curl u||^2),
/// Q-criterion coherent vortex core count, aerodynamic drag/lift, and spatial state digest.
ulong computeTurbulenceDigest(double dragSum, double liftSum) {
    double keSum = 0.0;
    double enstrophySum = 0.0;
    double maxQ = -1.0e9;
    ulong vortexCoreCount = 0;
    ulong digest = 0xCBF29CE484222325UL;

    for (size_t z = 1; z + 1 < NZ; z++) {
        for (size_t y = 1; y + 1 < NY; y++) {
            for (size_t x = 1; x + 1 < NX; x++) {
                const size_t idx = cellIndex(x, y, z);
                if (cellType[idx] == CELL_SOLID) continue;

                const double rho = rhoField[idx];
                const double ux = uxField[idx];
                const double uy = uyField[idx];
                const double uz = uzField[idx];
                keSum += 0.5 * rho * (ux * ux + uy * uy + uz * uz);

                const size_t xp = cellIndex(x + 1, y, z);
                const size_t xm = cellIndex(x - 1, y, z);
                const size_t yp = cellIndex(x, y + 1, z);
                const size_t ym = cellIndex(x, y - 1, z);
                const size_t zp = cellIndex(x, y, z + 1);
                const size_t zm = cellIndex(x, y, z - 1);

                // Central-difference velocity gradient tensor J_ij = du_i / dx_j
                const double dudx = 0.5 * (uxField[xp] - uxField[xm]);
                const double dudy = 0.5 * (uxField[yp] - uxField[ym]);
                const double dudz = 0.5 * (uxField[zp] - uxField[zm]);

                const double dvdx = 0.5 * (uyField[xp] - uyField[xm]);
                const double dvdy = 0.5 * (uyField[yp] - uyField[ym]);
                const double dvdz = 0.5 * (uyField[zp] - uyField[zm]);

                const double dwdx = 0.5 * (uzField[xp] - uzField[xm]);
                const double dwdy = 0.5 * (uzField[yp] - uzField[ym]);
                const double dwdz = 0.5 * (uzField[zp] - uzField[zm]);

                // Vorticity omega = curl(u)
                const double wx = dwdy - dvdz;
                const double wy = dudz - dwdx;
                const double wz = dvdx - dudy;
                enstrophySum += 0.5 * (wx * wx + wy * wy + wz * wz);

                // Q-criterion: Q = 0.5 * (||Omega||^2 - ||S||^2)
                const double sxy = 0.5 * (dudy + dvdx);
                const double sxz = 0.5 * (dudz + dwdx);
                const double syz = 0.5 * (dvdz + dwdy);
                const double sNorm2 = dudx * dudx + dvdy * dvdy + dwdz * dwdz +
                                      2.0 * (sxy * sxy + sxz * sxz + syz * syz);

                const double oxy = 0.5 * (dudy - dvdx);
                const double oxz = 0.5 * (dudz - dwdx);
                const double oyz = 0.5 * (dvdz - dwdy);
                const double oNorm2 = 2.0 * (oxy * oxy + oxz * oxz + oyz * oyz);

                const double qCrit = 0.5 * (oNorm2 - sNorm2);
                if (qCrit > maxQ) maxQ = qCrit;
                if (qCrit > 1.0e-5) vortexCoreCount++;

                if (((x ^ y ^ z) & 7) == 0) {
                    digest = hashDouble(digest, rho);
                    digest = hashDouble(digest, ux);
                    digest = hashDouble(digest, uy);
                    digest = hashDouble(digest, uz);
                    digest = hashDouble(digest, qCrit);
                }
            }
        }
    }

    digest = hashDouble(digest, keSum);
    digest = hashDouble(digest, enstrophySum);
    digest = hashDouble(digest, maxQ);
    digest = hashDouble(digest, dragSum);
    digest = hashDouble(digest, liftSum);
    digest = mix64(digest, vortexCoreCount);
    return digest;
}
