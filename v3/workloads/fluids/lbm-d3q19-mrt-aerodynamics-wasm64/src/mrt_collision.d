module mrt_collision;

import d3q19;

extern(C) @nogc nothrow:

// Exact d'Humieres et al. (2002) Phil. Trans. R. Soc. Lond. A 360:437-451
// Gram-Schmidt orthogonal 19x19 transformation matrix M (integer entries).
// Used both for analytical KAT orthogonality verification and exact moment basis documentation.
immutable byte[Q][Q] MRT_M = [
    // m0: rho
    [ 1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1],
    // m1: e
    [-30,-11,-11,-11,-11,-11,-11,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8,  8],
    // m2: eps
    [ 12, -4, -4, -4, -4, -4, -4,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1],
    // m3: jx
    [  0,  1, -1,  0,  0,  0,  0,  1, -1,  1, -1,  1, -1,  1, -1,  0,  0,  0,  0],
    // m4: qx
    [  0, -4,  4,  0,  0,  0,  0,  1, -1,  1, -1,  1, -1,  1, -1,  0,  0,  0,  0],
    // m5: jy
    [  0,  0,  0,  1, -1,  0,  0,  1,  1, -1, -1,  0,  0,  0,  0,  1, -1,  1, -1],
    // m6: qy
    [  0,  0,  0, -4,  4,  0,  0,  1,  1, -1, -1,  0,  0,  0,  0,  1, -1,  1, -1],
    // m7: jz
    [  0,  0,  0,  0,  0,  1, -1,  0,  0,  0,  0,  1,  1, -1, -1,  1,  1, -1, -1],
    // m8: qz
    [  0,  0,  0,  0,  0, -4,  4,  0,  0,  0,  0,  1,  1, -1, -1,  1,  1, -1, -1],
    // m9: 3*p_xx
    [  0,  2,  2, -1, -1, -1, -1,  1,  1,  1,  1,  1,  1,  1,  1, -2, -2, -2, -2],
    // m10: 3*pi_xx
    [  0, -4, -4,  2,  2,  2,  2,  1,  1,  1,  1,  1,  1,  1,  1, -2, -2, -2, -2],
    // m11: p_ww = p_yy - p_zz
    [  0,  0,  0,  1,  1, -1, -1,  1,  1,  1,  1, -1, -1, -1, -1,  0,  0,  0,  0],
    // m12: pi_ww
    [  0,  0,  0, -2, -2,  2,  2,  1,  1,  1,  1, -1, -1, -1, -1,  0,  0,  0,  0],
    // m13: p_xy
    [  0,  0,  0,  0,  0,  0,  0,  1, -1, -1,  1,  0,  0,  0,  0,  0,  0,  0,  0],
    // m14: p_yz
    [  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1, -1, -1,  1],
    // m15: p_zx
    [  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1, -1, -1,  1,  0,  0,  0,  0],
    // m16: m_x
    [  0,  0,  0,  0,  0,  0,  0,  1, -1,  1, -1, -1,  1, -1,  1,  0,  0,  0,  0],
    // m17: m_y
    [  0,  0,  0,  0,  0,  0,  0, -1, -1,  1,  1,  0,  0,  0,  0,  1, -1,  1, -1],
    // m18: m_z
    [  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  1, -1, -1, -1, -1,  1,  1]
];

// Diagonal squared row norms D_k = sum_i M[k][i]^2 for exact M^{-1} = M^T * D^{-1}
immutable int[Q] MRT_DIAG_NORM = [
    19, 2394, 252, 10, 40, 10, 40, 10, 40,
    36, 72, 12, 24, 4, 4, 4, 8, 8, 8
];

struct MrtParams {
    float nu0;       // molecular kinematic viscosity
    float s_e;       // energy relaxation rate (1.19)
    float s_eps;     // energy-squared relaxation rate (1.40)
    float s_q;       // heat flux relaxation rate (1.20)
    float s_pi;      // quartic stress relaxation rate (1.40)
    float s_m;       // third-order odd moment rate (1.98)
    float smagCs;    // Smagorinsky LES constant (0.14)
    float bodyFx;    // optional uniform driving body force
}

MrtParams makeHighReMrtParams(float nu0, float smagCs) {
    MrtParams p;
    p.nu0 = nu0;
    p.s_e = 1.19f;
    p.s_eps = 1.40f;
    p.s_q = 1.20f;
    p.s_pi = 1.40f;
    p.s_m = 1.98f;
    p.smagCs = smagCs;
    p.bodyFx = 0.0f;
    return p;
}

// Verify Gram-Schmidt orthogonality of MRT_M (M * M^T == diag(MRT_DIAG_NORM))
// Exercises signed byte->int sign-extension across the entire 19x19 matrix.
int verifyMrtOrthogonality() {
    for (int r = 0; r < Q; r++) {
        for (int c = 0; c < Q; c++) {
            int dot = 0;
            for (int k = 0; k < Q; k++) {
                // Explicit sign-extension from signed byte to int
                int a = cast(int)MRT_M[r][k];
                int b = cast(int)MRT_M[c][k];
                dot += a * b;
            }
            int expected = (r == c) ? MRT_DIAG_NORM[r] : 0;
            if (dot != expected) {
                return (r << 8) | c | 0x10000;
            }
        }
    }
    return 0;
}

// Scalar reference MRT single-cell collision used for KAT equilibrium invariance verification
void collideCellScalar(float* f, const MrtParams* p) {
    float[Q] m;
    for (int r = 0; r < Q; r++) {
        float sum = 0.0f;
        for (int k = 0; k < Q; k++) {
            sum += cast(float)(cast(int)MRT_M[r][k]) * f[k];
        }
        m[r] = sum;
    }

    float rho = m[0];
    float invRho = (rho > 1e-6f) ? (1.0f / rho) : 1.0f;
    float jx = m[3];
    float jy = m[5];
    float jz = m[7];
    float j2 = (jx * jx + jy * jy + jz * jz) * invRho;

    float[Q] meq;
    meq[0]  = rho;
    meq[1]  = -11.0f * rho + 19.0f * j2;
    meq[2]  = 3.0f * rho - 5.5f * j2;
    meq[3]  = jx;
    meq[4]  = (-2.0f / 3.0f) * jx;
    meq[5]  = jy;
    meq[6]  = (-2.0f / 3.0f) * jy;
    meq[7]  = jz;
    meq[8]  = (-2.0f / 3.0f) * jz;
    meq[9]  = (2.0f * jx * jx - jy * jy - jz * jz) * invRho;
    meq[10] = -0.5f * meq[9];
    meq[11] = (jy * jy - jz * jz) * invRho;
    meq[12] = -0.5f * meq[11];
    meq[13] = (jx * jy) * invRho;
    meq[14] = (jy * jz) * invRho;
    meq[15] = (jz * jx) * invRho;
    meq[16] = 0.0f;
    meq[17] = 0.0f;
    meq[18] = 0.0f;

    float s_nu = 1.0f / (3.0f * p.nu0 + 0.5f);
    float[Q] s = [
        0.0f, p.s_e, p.s_eps, 0.0f, p.s_q, 0.0f, p.s_q, 0.0f, p.s_q,
        s_nu, p.s_pi, s_nu, p.s_pi, s_nu, s_nu, s_nu, p.s_m, p.s_m, p.s_m
    ];

    for (int r = 0; r < Q; r++) {
        m[r] -= s[r] * (m[r] - meq[r]);
    }

    for (int i = 0; i < Q; i++) {
        float acc = 0.0f;
        for (int r = 0; r < Q; r++) {
            float invD = 1.0f / cast(float)MRT_DIAG_NORM[r];
            acc += (cast(float)(cast(int)MRT_M[r][i]) * invD) * m[r];
        }
        f[i] = acc;
    }
}

// 4-wide SIMD Gram-Schmidt D3Q19 MRT collision with Smagorinsky LES subgrid eddy viscosity.
// Operates directly on contiguous SoA population slices along the X axis (4 cells per vector).
void collideGridMrtSimd(LbmGrid* g, const MrtParams* p) {
    auto fBuf = (g.activeBuf == 0) ? &g.fA : &g.fB;

    const f32x4 vZero  = splat4(0.0f);
    const f32x4 vHalf  = splat4(0.5f);
    const f32x4 vOne   = splat4(1.0f);
    const f32x4 vTwo   = splat4(2.0f);
    const f32x4 vThree = splat4(3.0f);
    const f32x4 vFour  = splat4(4.0f);
    const f32x4 vEight = splat4(8.0f);
    const f32x4 v11    = splat4(11.0f);
    const f32x4 v12    = splat4(12.0f);
    const f32x4 v19    = splat4(19.0f);
    const f32x4 v30    = splat4(30.0f);
    const f32x4 v5p5   = splat4(5.5f);
    const f32x4 vM2d3  = splat4(-2.0f / 3.0f);
    const f32x4 vMHalf = splat4(-0.5f);

    const f32x4 vSe   = splat4(p.s_e);
    const f32x4 vSeps = splat4(p.s_eps);
    const f32x4 vSq   = splat4(p.s_q);
    const f32x4 vSpi  = splat4(p.s_pi);
    const f32x4 vSm   = splat4(p.s_m);
    const f32x4 vTau0 = splat4(3.0f * p.nu0 + 0.5f);
    const float cs2_18 = 18.0f * p.smagCs * p.smagCs;
    const f32x4 vFx   = splat4(p.bodyFx);

    // Precomputed exact inverse diagonal norms 1 / MRT_DIAG_NORM[r]
    const f32x4 inv19   = splat4(1.0f / 19.0f);
    const f32x4 inv2394 = splat4(1.0f / 2394.0f);
    const f32x4 inv252  = splat4(1.0f / 252.0f);
    const f32x4 inv10   = splat4(1.0f / 10.0f);
    const f32x4 inv40   = splat4(1.0f / 40.0f);
    const f32x4 inv36   = splat4(1.0f / 36.0f);
    const f32x4 inv72   = splat4(1.0f / 72.0f);
    const f32x4 inv12   = splat4(1.0f / 12.0f);
    const f32x4 inv24   = splat4(1.0f / 24.0f);
    const f32x4 inv4    = splat4(0.25f);
    const f32x4 inv8    = splat4(0.125f);

    for (int idx = 0; idx < NCELLS; idx += 4) {
        // Check if all 4 cells are solid (signed negative tag -> skip collision!)
        int t0 = cast(int)g.cellType[idx + 0];
        int t1 = cast(int)g.cellType[idx + 1];
        int t2 = cast(int)g.cellType[idx + 2];
        int t3 = cast(int)g.cellType[idx + 3];
        if (t0 < 0 && t1 < 0 && t2 < 0 && t3 < 0) {
            store4(&g.ux[idx], vZero);
            store4(&g.uy[idx], vZero);
            store4(&g.uz[idx], vZero);
            continue;
        }

        // Load 19 populations for 4 contiguous X-cells
        f32x4 f0  = load4(&(*fBuf)[0][idx]);
        f32x4 f1  = load4(&(*fBuf)[1][idx]);
        f32x4 f2  = load4(&(*fBuf)[2][idx]);
        f32x4 f3  = load4(&(*fBuf)[3][idx]);
        f32x4 f4  = load4(&(*fBuf)[4][idx]);
        f32x4 f5  = load4(&(*fBuf)[5][idx]);
        f32x4 f6  = load4(&(*fBuf)[6][idx]);
        f32x4 f7  = load4(&(*fBuf)[7][idx]);
        f32x4 f8  = load4(&(*fBuf)[8][idx]);
        f32x4 f9  = load4(&(*fBuf)[9][idx]);
        f32x4 f10 = load4(&(*fBuf)[10][idx]);
        f32x4 f11 = load4(&(*fBuf)[11][idx]);
        f32x4 f12 = load4(&(*fBuf)[12][idx]);
        f32x4 f13 = load4(&(*fBuf)[13][idx]);
        f32x4 f14 = load4(&(*fBuf)[14][idx]);
        f32x4 f15 = load4(&(*fBuf)[15][idx]);
        f32x4 f16 = load4(&(*fBuf)[16][idx]);
        f32x4 f17 = load4(&(*fBuf)[17][idx]);
        f32x4 f18 = load4(&(*fBuf)[18][idx]);

        // Common sub-expressions for fast O(N) structured Gram-Schmidt transform m = M * f
        f32x4 s12 = f1 + f2;   f32x4 d12 = f1 - f2;
        f32x4 s34 = f3 + f4;   f32x4 d34 = f3 - f4;
        f32x4 s56 = f5 + f6;   f32x4 d56 = f5 - f6;

        f32x4 s78   = f7 + f8;     f32x4 d78   = f7 - f8;
        f32x4 s910  = f9 + f10;    f32x4 d910  = f9 - f10;
        f32x4 s1112 = f11 + f12;   f32x4 d1112 = f11 - f12;
        f32x4 s1314 = f13 + f14;   f32x4 d1314 = f13 - f14;
        f32x4 s1516 = f15 + f16;   f32x4 d1516 = f15 - f16;
        f32x4 s1718 = f17 + f18;   f32x4 d1718 = f17 - f18;

        f32x4 sAxis = s12 + s34 + s56;
        f32x4 sXY   = s78 + s910;
        f32x4 sXZ   = s1112 + s1314;
        f32x4 sYZ   = s1516 + s1718;
        f32x4 sDiag = sXY + sXZ + sYZ;

        f32x4 dxXY  = d78 + d910;
        f32x4 dxXZ  = d1112 + d1314;
        f32x4 dyXY  = s78 - s910;
        f32x4 dyYZ  = d1516 + d1718;
        f32x4 dzXZ  = s1112 - s1314;
        f32x4 dzYZ  = s1516 - s1718;

        // Forward MRT transform m = M * f (exact match to MRT_M)
        f32x4 m0  = f0 + sAxis + sDiag;
        f32x4 m1  = vEight * sDiag - v11 * sAxis - v30 * f0;
        f32x4 m2  = v12 * f0 - vFour * sAxis + sDiag;

        f32x4 m3  = d12 + dxXY + dxXZ;
        f32x4 m4  = (dxXY + dxXZ) - vFour * d12;

        f32x4 m5  = d34 + dyXY + dyYZ;
        f32x4 m6  = (dyXY + dyYZ) - vFour * d34;

        f32x4 m7  = d56 + dzXZ + dzYZ;
        f32x4 m8  = (dzXZ + dzYZ) - vFour * d56;

        f32x4 m9  = vTwo * s12 - (s34 + s56) + (sXY + sXZ) - vTwo * sYZ;
        f32x4 m10 = vTwo * (s34 + s56) - vFour * s12 + (sXY + sXZ) - vTwo * sYZ;
        f32x4 m11 = (s34 - s56) + (sXY - sXZ);
        f32x4 m12 = vTwo * (s56 - s34) + (sXY - sXZ);

        f32x4 m13 = d78 - d910;
        f32x4 m14 = d1516 - d1718;
        f32x4 m15 = d1112 - d1314;

        f32x4 m16 = dxXY - dxXZ;
        f32x4 m17 = dyYZ - dyXY;
        f32x4 m18 = dzXZ - dzYZ;

        // Safe reciprocal density & macroscopic velocities
        f32x4 rho = m0;
        f32x4 invRho = vOne / rho;
        f32x4 jx = m3 + vFx;
        f32x4 jy = m5;
        f32x4 jz = m7;

        f32x4 ux = jx * invRho;
        f32x4 uy = jy * invRho;
        f32x4 uz = jz * invRho;

        store4(&g.rho[idx], rho);
        store4(&g.ux[idx], ux);
        store4(&g.uy[idx], uy);
        store4(&g.uz[idx], uz);

        // Analytical MRT equilibrium moments m_eq
        f32x4 jx2 = jx * jx;
        f32x4 jy2 = jy * jy;
        f32x4 jz2 = jz * jz;
        f32x4 j2  = (jx2 + jy2 + jz2) * invRho;

        f32x4 meq1  = v19 * j2 - v11 * rho;
        f32x4 meq2  = vThree * rho - v5p5 * j2;
        f32x4 meq4  = vM2d3 * jx;
        f32x4 meq6  = vM2d3 * jy;
        f32x4 meq8  = vM2d3 * jz;
        f32x4 meq9  = (vTwo * jx2 - jy2 - jz2) * invRho;
        f32x4 meq10 = vMHalf * meq9;
        f32x4 meq11 = (jy2 - jz2) * invRho;
        f32x4 meq12 = vMHalf * meq11;
        f32x4 meq13 = (jx * jy) * invRho;
        f32x4 meq14 = (jy * jz) * invRho;
        f32x4 meq15 = (jz * jx) * invRho;

        // Non-equilibrium viscous stress moments for Smagorinsky LES high-Re stabilization
        f32x4 neq9  = m9  - meq9;
        f32x4 neq11 = m11 - meq11;
        f32x4 neq13 = m13 - meq13;
        f32x4 neq14 = m14 - meq14;
        f32x4 neq15 = m15 - meq15;

        // Exact Frobenius norm squared of non-equilibrium stress tensor from MRT moments:
        // Q_xx = (1/3)*neq9, Q_yy = (-1/6)*neq9 + 0.5*neq11, Q_zz = (-1/6)*neq9 - 0.5*neq11
        // => Q_xx^2 + Q_yy^2 + Q_zz^2 = (1/6)*neq9^2 + (1/2)*neq11^2
        f32x4 qNormSq = (splat4(1.0f / 6.0f) * neq9 * neq9)
                      + (vHalf * neq11 * neq11)
                      + vTwo * (neq13 * neq13 + neq14 * neq14 + neq15 * neq15);

        // Compute per-lane Smagorinsky effective relaxation rate s_nu_eff = 1 / tau_eff
        float[4] qArr;
        float[4] rhoArr;
        float[4] sNuArr;
        float[4] nuArr;
        store4(qArr.ptr, qNormSq);
        store4(rhoArr.ptr, rho);

        float tau0 = 3.0f * p.nu0 + 0.5f;
        for (int lane = 0; lane < 4; lane++) {
            float piMag = fastSqrt(2.0f * qArr[lane]);
            float invR = (rhoArr[lane] > 1e-4f) ? (1.0f / rhoArr[lane]) : 1.0f;
            float tauEff = 0.5f * (tau0 + fastSqrt(tau0 * tau0 + cs2_18 * piMag * invR));
            // Clamp relaxation time to physically stable range
            if (tauEff < 0.505f) tauEff = 0.505f;
            if (tauEff > 2.5f) tauEff = 2.5f;
            sNuArr[lane] = 1.0f / tauEff;
            nuArr[lane] = (tauEff - 0.5f) / 3.0f;
        }
        f32x4 vSnu = load4(sNuArr.ptr);
        store4(&g.nuEff[idx], load4(nuArr.ptr));

        // Relax moments in moment space: m* = m - S * (m - m_eq)
        f32x4 r0  = m0;
        f32x4 r1  = m1  - vSe   * (m1  - meq1);
        f32x4 r2  = m2  - vSeps * (m2  - meq2);
        f32x4 r3  = jx;
        f32x4 r4  = m4  - vSq   * (m4  - meq4);
        f32x4 r5  = jy;
        f32x4 r6  = m6  - vSq   * (m6  - meq6);
        f32x4 r7  = jz;
        f32x4 r8  = m8  - vSq   * (m8  - meq8);
        f32x4 r9  = m9  - vSnu  * neq9;
        f32x4 r10 = m10 - vSpi  * (m10 - meq10);
        f32x4 r11 = m11 - vSnu  * neq11;
        f32x4 r12 = m12 - vSpi  * (m12 - meq12);
        f32x4 r13 = m13 - vSnu  * neq13;
        f32x4 r14 = m14 - vSnu  * neq14;
        f32x4 r15 = m15 - vSnu  * neq15;
        f32x4 r16 = m16 - vSm   * m16;
        f32x4 r17 = m17 - vSm   * m17;
        f32x4 r18 = m18 - vSm   * m18;

        // Pre-scale relaxed moments by D^{-1} for exact M^{-1} = M^T * D^{-1}
        f32x4 k0  = r0  * inv19;
        f32x4 k1  = r1  * inv2394;
        f32x4 k2  = r2  * inv252;
        f32x4 k3  = r3  * inv10;
        f32x4 k4  = r4  * inv40;
        f32x4 k5  = r5  * inv10;
        f32x4 k6  = r6  * inv40;
        f32x4 k7  = r7  * inv10;
        f32x4 k8  = r8  * inv40;
        f32x4 k9  = r9  * inv36;
        f32x4 k10 = r10 * inv72;
        f32x4 k11 = r11 * inv12;
        f32x4 k12 = r12 * inv24;
        f32x4 k13 = r13 * inv4;
        f32x4 k14 = r14 * inv4;
        f32x4 k15 = r15 * inv4;
        f32x4 k16 = r16 * inv8;
        f32x4 k17 = r17 * inv8;
        f32x4 k18 = r18 * inv8;

        // Structured inverse transform f* = M^T * k
        f32x4 baseAxis = k0 - v11 * k1 - vFour * k2;
        f32x4 baseDiag = k0 + vEight * k1 + k2;

        f32x4 nf0  = k0 - v30 * k1 + v12 * k2;

        f32x4 axX  = baseAxis + vTwo * k9 - vFour * k10;
        f32x4 odX  = k3 - vFour * k4;
        f32x4 nf1  = axX + odX;
        f32x4 nf2  = axX - odX;

        f32x4 axY  = baseAxis - k9 + vTwo * k10 + k11 - vTwo * k12;
        f32x4 odY  = k5 - vFour * k6;
        f32x4 nf3  = axY + odY;
        f32x4 nf4  = axY - odY;

        f32x4 axZ  = baseAxis - k9 + vTwo * k10 - k11 + vTwo * k12;
        f32x4 odZ  = k7 - vFour * k8;
        f32x4 nf5  = axZ + odZ;
        f32x4 nf6  = axZ - odZ;

        // XY diagonals: 7 (+,+), 8 (-,+), 9 (+,-), 10 (-,-)
        f32x4 dXY  = baseDiag + k9 + k10 + k11 + k12;
        f32x4 xXY  = k3 + k4 + k16;
        f32x4 yXY  = k5 + k6 - k17;
        f32x4 nf7  = dXY + xXY + yXY + k13;
        f32x4 nf8  = dXY - xXY + yXY - k13;
        f32x4 nf9  = dXY + xXY - yXY - k13;
        f32x4 nf10 = dXY - xXY - yXY + k13;

        // XZ diagonals: 11 (+,+), 12 (-,+), 13 (+,-), 14 (-,-)
        f32x4 dXZ  = baseDiag + k9 + k10 - k11 - k12;
        f32x4 xXZ  = k3 + k4 - k16;
        f32x4 zXZ  = k7 + k8 + k18;
        f32x4 nf11 = dXZ + xXZ + zXZ + k15;
        f32x4 nf12 = dXZ - xXZ + zXZ - k15;
        f32x4 nf13 = dXZ + xXZ - zXZ - k15;
        f32x4 nf14 = dXZ - xXZ - zXZ + k15;

        // YZ diagonals: 15 (+,+), 16 (-,+), 17 (+,-), 18 (-,-)
        f32x4 dYZ  = baseDiag - vTwo * (k9 + k10);
        f32x4 yYZ  = k5 + k6 + k17;
        f32x4 zYZ  = k7 + k8 - k18;
        f32x4 nf15 = dYZ + yYZ + zYZ + k14;
        f32x4 nf16 = dYZ - yYZ + zYZ - k14;
        f32x4 nf17 = dYZ + yYZ - zYZ - k14;
        f32x4 nf18 = dYZ - yYZ - zYZ + k14;

        // If all 4 cells are fluid/boundary (non-solid), store directly in SIMD
        if (t0 >= 0 && t1 >= 0 && t2 >= 0 && t3 >= 0) {
            store4(&(*fBuf)[0][idx],  nf0);
            store4(&(*fBuf)[1][idx],  nf1);
            store4(&(*fBuf)[2][idx],  nf2);
            store4(&(*fBuf)[3][idx],  nf3);
            store4(&(*fBuf)[4][idx],  nf4);
            store4(&(*fBuf)[5][idx],  nf5);
            store4(&(*fBuf)[6][idx],  nf6);
            store4(&(*fBuf)[7][idx],  nf7);
            store4(&(*fBuf)[8][idx],  nf8);
            store4(&(*fBuf)[9][idx],  nf9);
            store4(&(*fBuf)[10][idx], nf10);
            store4(&(*fBuf)[11][idx], nf11);
            store4(&(*fBuf)[12][idx], nf12);
            store4(&(*fBuf)[13][idx], nf13);
            store4(&(*fBuf)[14][idx], nf14);
            store4(&(*fBuf)[15][idx], nf15);
            store4(&(*fBuf)[16][idx], nf16);
            store4(&(*fBuf)[17][idx], nf17);
            store4(&(*fBuf)[18][idx], nf18);
        } else {
            // Mixed fluid/solid 4-cell lane: only commit fluid lanes
            f32x4[Q] nf = [
                nf0, nf1, nf2, nf3, nf4, nf5, nf6, nf7, nf8, nf9,
                nf10, nf11, nf12, nf13, nf14, nf15, nf16, nf17, nf18
            ];
            int[4] tags = [t0, t1, t2, t3];
            for (int q = 0; q < Q; q++) {
                float[4] tmp;
                store4(tmp.ptr, nf[q]);
                for (int lane = 0; lane < 4; lane++) {
                    if (tags[lane] >= 0) {
                        (*fBuf)[q][idx + lane] = tmp[lane];
                    }
                }
            }
            for (int lane = 0; lane < 4; lane++) {
                if (tags[lane] < 0) {
                    g.ux[idx + lane] = 0.0f;
                    g.uy[idx + lane] = 0.0f;
                    g.uz[idx + lane] = 0.0f;
                }
            }
        }
    }
}
