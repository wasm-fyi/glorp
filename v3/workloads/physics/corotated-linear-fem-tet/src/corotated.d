module corotated;

import mat3;
import mesh;

@nogc nothrow:

// Extract deformation gradient F = D_s * D_m^{-1} for tetrahedron e from nodal vector x
Mat3 computeDeformationGradient(const ref TetMesh m, size_t e, const(double)* x) {
    const(TetElement)* tet = &m.tets[e];
    size_t i0 = cast(size_t)tet.n[0] * 3;
    size_t i1 = cast(size_t)tet.n[1] * 3;
    size_t i2 = cast(size_t)tet.n[2] * 3;
    size_t i3 = cast(size_t)tet.n[3] * 3;

    Vec3 p0 = v3(x[i0], x[i0 + 1], x[i0 + 2]);
    Vec3 d1 = v3(x[i1] - p0.x, x[i1 + 1] - p0.y, x[i1 + 2] - p0.z);
    Vec3 d2 = v3(x[i2] - p0.x, x[i2 + 1] - p0.y, x[i2 + 2] - p0.z);
    Vec3 d3 = v3(x[i3] - p0.x, x[i3 + 1] - p0.y, x[i3 + 2] - p0.z);

    Mat3 ds = mat3FromCols(d1, d2, d3);
    return mat3Mul(ds, tet.dmInv);
}

// Update per-tet polar rotations R_e, assemble corotated internal elastic forces fInt,
// and compute total corotational elastic strain energy.
double updateRotationsAndForces(ref TetMesh m, const(double)* x, double* fInt,
                                out double rotTraceSum) {
    foreach (i; 0 .. m.numDofs) {
        fInt[i] = 0.0;
    }

    double totalEnergy = 0.0;
    double traceAcc = 0.0;

    foreach (e; 0 .. m.numTets) {
        const(TetElement)* tet = &m.tets[e];
        Mat3 F = computeDeformationGradient(m, e, x);
        Mat3 R = polarRotation(F);
        m.rotations[e] = R;

        traceAcc += R.m[0] + R.m[4] + R.m[8];

        // tr(R^T F - I) = (R : F) - 3
        double trStrain = mat3DoubleDot(R, F) - 3.0;
        double mu = tet.mu;
        double lam = tet.lambda;

        // Corotated PK1 stress: P = 2*mu*(F - R) + lam * tr(R^T F - I) * R
        Mat3 P;
        double diffSq = 0.0;
        foreach (k; 0 .. 9) {
            double d = F.m[k] - R.m[k];
            diffSq += d * d;
            P.m[k] = 2.0 * mu * d + (lam * trStrain) * R.m[k];
        }

        totalEnergy += tet.restVol * (mu * diffSq + 0.5 * lam * trStrain * trStrain);

        // Force matrix H = -V_e * P * D_m^{-T}
        Mat3 H = mat3MulTransB(P, tet.dmInv);
        double scale = -tet.restVol;

        size_t i0 = cast(size_t)tet.n[0] * 3;
        size_t i1 = cast(size_t)tet.n[1] * 3;
        size_t i2 = cast(size_t)tet.n[2] * 3;
        size_t i3 = cast(size_t)tet.n[3] * 3;

        double f1x = scale * H.m[0]; double f1y = scale * H.m[3]; double f1z = scale * H.m[6];
        double f2x = scale * H.m[1]; double f2y = scale * H.m[4]; double f2z = scale * H.m[7];
        double f3x = scale * H.m[2]; double f3y = scale * H.m[5]; double f3z = scale * H.m[8];

        fInt[i1 + 0] += f1x; fInt[i1 + 1] += f1y; fInt[i1 + 2] += f1z;
        fInt[i2 + 0] += f2x; fInt[i2 + 1] += f2y; fInt[i2 + 2] += f2z;
        fInt[i3 + 0] += f3x; fInt[i3 + 1] += f3y; fInt[i3 + 2] += f3z;

        fInt[i0 + 0] -= (f1x + f2x + f3x);
        fInt[i0 + 1] -= (f1y + f2y + f3y);
        fInt[i0 + 2] -= (f1z + f2z + f3z);
    }

    rotTraceSum = traceAcc;
    return totalEnergy;
}

// Matrix-free corotated stiffness product: outVec += coeff * K(R) * p
// Since K_e(R_e) is SPD: dP = 2*mu*dF + lam * (R : dF) * R,
// df_int = -V_e * dP * D_m^{-T}, so K(R) p = -df_int = +V_e * dP * D_m^{-T}.
void addStiffnessMatVec(const ref TetMesh m, const(double)* p, double coeff, double* outVec) {
    foreach (e; 0 .. m.numTets) {
        const(TetElement)* tet = &m.tets[e];
        const(Mat3)* R = &m.rotations[e];

        size_t i0 = cast(size_t)tet.n[0] * 3;
        size_t i1 = cast(size_t)tet.n[1] * 3;
        size_t i2 = cast(size_t)tet.n[2] * 3;
        size_t i3 = cast(size_t)tet.n[3] * 3;

        Vec3 p0 = v3(p[i0], p[i0 + 1], p[i0 + 2]);
        Vec3 d1 = v3(p[i1] - p0.x, p[i1 + 1] - p0.y, p[i1 + 2] - p0.z);
        Vec3 d2 = v3(p[i2] - p0.x, p[i2 + 1] - p0.y, p[i2 + 2] - p0.z);
        Vec3 d3 = v3(p[i3] - p0.x, p[i3 + 1] - p0.y, p[i3 + 2] - p0.z);

        Mat3 dDs = mat3FromCols(d1, d2, d3);
        Mat3 dF = mat3Mul(dDs, tet.dmInv);

        double rDotDf = mat3DoubleDot(*R, dF);
        double twoMu = 2.0 * tet.mu;
        double lamTerm = tet.lambda * rDotDf;

        Mat3 dP;
        foreach (k; 0 .. 9) {
            dP.m[k] = twoMu * dF.m[k] + lamTerm * R.m[k];
        }

        Mat3 dH = mat3MulTransB(dP, tet.dmInv);
        double scale = coeff * tet.restVol;

        double k1x = scale * dH.m[0]; double k1y = scale * dH.m[3]; double k1z = scale * dH.m[6];
        double k2x = scale * dH.m[1]; double k2y = scale * dH.m[4]; double k2z = scale * dH.m[7];
        double k3x = scale * dH.m[2]; double k3y = scale * dH.m[5]; double k3z = scale * dH.m[8];

        outVec[i1 + 0] += k1x; outVec[i1 + 1] += k1y; outVec[i1 + 2] += k1z;
        outVec[i2 + 0] += k2x; outVec[i2 + 1] += k2y; outVec[i2 + 2] += k2z;
        outVec[i3 + 0] += k3x; outVec[i3 + 1] += k3y; outVec[i3 + 2] += k3z;

        outVec[i0 + 0] -= (k1x + k2x + k3x);
        outVec[i0 + 1] -= (k1y + k2y + k3y);
        outVec[i0 + 2] -= (k1z + k2z + k3z);
    }
}

// Assemble exact diagonal of K(R) for Jacobi preconditioning:
// For shape gradients g_a (a=0..3) where g_1,g_2,g_3 are rows of D_m^{-1} and g_0 = -(g_1+g_2+g_3),
// diagonal entry for node a, axis d is V_e * (2*mu*||g_a||^2 + lam * (R_row_d . g_a)^2).
void assembleStiffnessDiag(const ref TetMesh m, double coeff, double* diag) {
    foreach (e; 0 .. m.numTets) {
        const(TetElement)* tet = &m.tets[e];
        const(Mat3)* R = &m.rotations[e];
        const(Mat3)* dmInv = &tet.dmInv;

        // Rows of D_m^{-1} are gradients of barycentric basis functions N_1, N_2, N_3
        Vec3[4] grad;
        grad[1] = v3(dmInv.m[0], dmInv.m[1], dmInv.m[2]);
        grad[2] = v3(dmInv.m[3], dmInv.m[4], dmInv.m[5]);
        grad[3] = v3(dmInv.m[6], dmInv.m[7], dmInv.m[8]);
        grad[0] = v3(-(grad[1].x + grad[2].x + grad[3].x),
                     -(grad[1].y + grad[2].y + grad[3].y),
                     -(grad[1].z + grad[2].z + grad[3].z));

        double scale = coeff * tet.restVol;
        double twoMu = 2.0 * tet.mu;
        double lam = tet.lambda;

        foreach (a; 0 .. 4) {
            size_t base = cast(size_t)tet.n[a] * 3;
            Vec3 g = grad[a];
            double g2 = v3Dot(g, g);
            foreach (d; 0 .. 3) {
                double rDotG = R.m[d * 3 + 0] * g.x + R.m[d * 3 + 1] * g.y + R.m[d * 3 + 2] * g.z;
                diag[base + d] += scale * (twoMu * g2 + lam * rDotG * rDotG);
            }
        }
    }
}
