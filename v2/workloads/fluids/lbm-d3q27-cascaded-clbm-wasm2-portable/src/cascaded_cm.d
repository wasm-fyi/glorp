module cascaded_cm;

import d3q27;

nothrow @nogc:

private pragma(inline, true)
double fastSqrt(double x) {
    if (x <= 0.0) return 0.0;
    // Newton-Raphson refinement initialized by fast bit approximation
    ulong bits = *cast(ulong*)&x;
    bits = (bits >> 1) + 0x1FF8000000000000UL;
    double y = *cast(double*)&bits;
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    return y;
}

/// Forward 1D central-moment transform with shift u:
/// (g[-1], g[0], g[+1]) -> (k0, k1, k2) where k_p = sum_{c in {-1,0,1}} (c - u)^p g[c]
private pragma(inline, true)
void fwd1D(double gm, double g0, double gp, double u,
           out double k0, out double k1, out double k2) {
    const double s = gm + gp;
    const double d = gp - gm;
    k0 = s + g0;
    k1 = d - u * k0;
    k2 = s - 2.0 * u * d + (u * u) * k0;
}

/// Exact inverse 1D central-moment transform with shift u:
/// (k0, k1, k2) -> (g[-1], g[0], g[+1])
private pragma(inline, true)
void inv1D(double k0, double k1, double k2, double u,
           out double gm, out double g0, out double gp) {
    const double r0 = k0;
    const double r1 = k1 + u * k0;
    const double r2 = k2 + 2.0 * u * k1 + (u * u) * k0;
    g0 = r0 - r2;
    gp = 0.5 * (r2 + r1);
    gm = 0.5 * (r2 - r1);
}

/// Performs exact factorized D3Q27 central-moment cascaded collision with Smagorinsky LES
/// subgrid eddy viscosity and Galilean-invariant high-order moment stabilization.
void collideAllCascaded(ref double[NCELLS][Q] fSrc, double fxBody, double fyBody, double fzBody) {
    // High-order central-moment relaxation rates tuned for ultra-low viscosity stability
    enum double OMEGA_BULK = 1.0;
    enum double OMEGA_3 = 1.15;
    enum double OMEGA_4 = 1.25;
    enum double OMEGA_5 = 1.40;
    enum double OMEGA_6 = 1.50;
    enum double CS_LES_COEFF = 18.0 * SMAGORINSKY_CS * SMAGORINSKY_CS;
    enum double TAU0 = 3.0 * NU0 + 0.5;

    double[Q] f = void;
    double[Q] t1 = void;
    double[Q] t2 = void;
    double[Q] k = void;

    for (size_t idx = 0; idx < NCELLS; idx++) {
        if (cellType[idx] == CELL_SOLID) continue;

        // 1. Gather 27 populations from SoA memory64 planes
        for (size_t q = 0; q < Q; q++) {
            f[q] = fSrc[q][idx];
        }

        // 2. Compute macroscopic density and velocity (with Guo half-force shift)
        double rho = 0.0;
        double mx = 0.0;
        double my = 0.0;
        double mz = 0.0;
        for (size_t q = 0; q < Q; q++) {
            const double fq = f[q];
            rho += fq;
            mx += CX[q] * fq;
            my += CY[q] * fq;
            mz += CZ[q] * fq;
        }
        if (rho < 0.25) rho = 0.25;
        const double invRho = 1.0 / rho;
        const double ux = (mx + 0.5 * fxBody) * invRho;
        const double uy = (my + 0.5 * fyBody) * invRho;
        const double uz = (mz + 0.5 * fzBody) * invRho;

        rhoField[idx] = rho;
        uxField[idx] = ux;
        uyField[idx] = uy;
        uzField[idx] = uz;

        // 3. Exact 3D factorized forward central-moment transform: X -> Y -> Z
        // Pass X: for each (b, c), transform along a in {0, 1, 2}
        for (size_t bc = 0; bc < 9; bc++) {
            const size_t base = bc * 3;
            fwd1D(f[base + 0], f[base + 1], f[base + 2], ux,
                  t1[base + 0], t1[base + 1], t1[base + 2]);
        }

        // Pass Y: for each (p, c), transform along b in {0, 1, 2}
        for (size_t c = 0; c < 3; c++) {
            const size_t cOff = c * 9;
            for (size_t p = 0; p < 3; p++) {
                fwd1D(t1[cOff + 0 + p], t1[cOff + 3 + p], t1[cOff + 6 + p], uy,
                      t2[cOff + 0 + p], t2[cOff + 3 + p], t2[cOff + 6 + p]);
            }
        }

        // Pass Z: for each (p, q), transform along c in {0, 1, 2}
        for (size_t pq = 0; pq < 9; pq++) {
            fwd1D(t2[pq], t2[9 + pq], t2[18 + pq], uz,
                  k[pq], k[9 + pq], k[18 + pq]);
        }

        // Index helper: k[r*9 + q*3 + p] == kappa_{p, q, r}
        // Conserved + Guo forcing update on 1st-order central moments:
        // Pre-collision kappa_{100} = -0.5 * fxBody -> post-collision = +0.5 * fxBody
        k[0 * 9 + 0 * 3 + 0] = rho;
        k[0 * 9 + 0 * 3 + 1] = 0.5 * fxBody;
        k[0 * 9 + 1 * 3 + 0] = 0.5 * fyBody;
        k[1 * 9 + 0 * 3 + 0] = 0.5 * fzBody;

        // 4. 2nd-order central moments & Smagorinsky LES adaptive shear relaxation
        const double k200 = k[0 * 9 + 0 * 3 + 2];
        const double k020 = k[0 * 9 + 2 * 3 + 0];
        const double k002 = k[2 * 9 + 0 * 3 + 0];
        const double k110 = k[0 * 9 + 1 * 3 + 1];
        const double k101 = k[1 * 9 + 0 * 3 + 1];
        const double k011 = k[1 * 9 + 1 * 3 + 0];

        const double eq2 = rho * CS2;
        const double pxx = k200 - eq2;
        const double pyy = k020 - eq2;
        const double pzz = k002 - eq2;

        // Frobenius norm of non-equilibrium stress tensor for Smagorinsky subgrid viscosity
        const double piNorm2 = pxx * pxx + pyy * pyy + pzz * pzz +
                               2.0 * (k110 * k110 + k101 * k101 + k011 * k011);
        const double piNorm = fastSqrt(piNorm2);
        const double tauEff = 0.5 * (TAU0 + fastSqrt(TAU0 * TAU0 + CS_LES_COEFF * piNorm * invRho));
        const double omegaS = 1.0 / tauEff;
        const double oneMinusOs = 1.0 - omegaS;

        // Split diagonal normal stresses into trace (bulk) + traceless shear modes
        const double trace = k200 + k020 + k002;
        const double diff1 = k200 - k020;
        const double diff2 = k200 - k002;

        const double tracePost = trace + OMEGA_BULK * (rho - trace);
        const double diff1Post = oneMinusOs * diff1;
        const double diff2Post = oneMinusOs * diff2;

        const double k200Post = (tracePost + diff1Post + diff2Post) * CS2;
        k[0 * 9 + 0 * 3 + 2] = k200Post;
        k[0 * 9 + 2 * 3 + 0] = k200Post - diff1Post;
        k[2 * 9 + 0 * 3 + 0] = k200Post - diff2Post;

        // Off-diagonal shear stresses relaxed with omegaS
        k[0 * 9 + 1 * 3 + 1] = oneMinusOs * k110;
        k[1 * 9 + 0 * 3 + 1] = oneMinusOs * k101;
        k[1 * 9 + 1 * 3 + 0] = oneMinusOs * k011;

        // 5. 3rd-order central moments (7 moments, Gaussian eq = 0)
        const double om3 = 1.0 - OMEGA_3;
        k[0 * 9 + 1 * 3 + 2] *= om3; // 210
        k[0 * 9 + 2 * 3 + 1] *= om3; // 120
        k[1 * 9 + 0 * 3 + 2] *= om3; // 201
        k[2 * 9 + 0 * 3 + 1] *= om3; // 102
        k[1 * 9 + 2 * 3 + 0] *= om3; // 021
        k[2 * 9 + 1 * 3 + 0] *= om3; // 012
        k[1 * 9 + 1 * 3 + 1] *= om3; // 111

        // 6. 4th-order central moments (6 moments: 220/202/022 eq = rho/9; 211/121/112 eq = 0)
        const double om4 = 1.0 - OMEGA_4;
        const double eq4 = rho * (1.0 / 9.0);
        k[0 * 9 + 2 * 3 + 2] = om4 * k[0 * 9 + 2 * 3 + 2] + OMEGA_4 * eq4; // 220
        k[2 * 9 + 0 * 3 + 2] = om4 * k[2 * 9 + 0 * 3 + 2] + OMEGA_4 * eq4; // 202
        k[2 * 9 + 2 * 3 + 0] = om4 * k[2 * 9 + 2 * 3 + 0] + OMEGA_4 * eq4; // 022
        k[1 * 9 + 1 * 3 + 2] *= om4; // 211
        k[1 * 9 + 2 * 3 + 1] *= om4; // 121
        k[2 * 9 + 1 * 3 + 1] *= om4; // 112

        // 7. 5th-order central moments (3 moments, eq = 0)
        const double om5 = 1.0 - OMEGA_5;
        k[1 * 9 + 2 * 3 + 2] *= om5; // 221
        k[2 * 9 + 1 * 3 + 2] *= om5; // 212
        k[2 * 9 + 2 * 3 + 1] *= om5; // 122

        // 8. 6th-order central moment (1 moment: 222 eq = rho/27)
        const double eq6 = rho * (1.0 / 27.0);
        k[2 * 9 + 2 * 3 + 2] = (1.0 - OMEGA_6) * k[2 * 9 + 2 * 3 + 2] + OMEGA_6 * eq6;

        // 9. Exact 3D factorized inverse central-moment transform: Z -> Y -> X
        // Inverse Pass Z
        for (size_t pq = 0; pq < 9; pq++) {
            inv1D(k[pq], k[9 + pq], k[18 + pq], uz,
                  t2[pq], t2[9 + pq], t2[18 + pq]);
        }

        // Inverse Pass Y
        for (size_t c = 0; c < 3; c++) {
            const size_t cOff = c * 9;
            for (size_t p = 0; p < 3; p++) {
                inv1D(t2[cOff + 0 + p], t2[cOff + 3 + p], t2[cOff + 6 + p], uy,
                      t1[cOff + 0 + p], t1[cOff + 3 + p], t1[cOff + 6 + p]);
            }
        }

        // Inverse Pass X
        for (size_t bc = 0; bc < 9; bc++) {
            const size_t base = bc * 3;
            inv1D(t1[base + 0], t1[base + 1], t1[base + 2], ux,
                  f[base + 0], f[base + 1], f[base + 2]);
        }

        // 10. Scatter post-collision populations back into SoA memory64 planes
        for (size_t q = 0; q < Q; q++) {
            fSrc[q][idx] = f[q];
        }
    }
}
