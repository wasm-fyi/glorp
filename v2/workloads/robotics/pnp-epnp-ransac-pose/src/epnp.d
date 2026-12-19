module epnp;

import math_simd;

@nogc nothrow:

enum int MAX_PTS = 64;

struct EpnpWorkspace {
    Vec3[4] cw;
    double[4 * MAX_PTS] alphas;
    float[144] mtm_f;
    double[144] mtm;
    double[144] eigvecs;
    double[12] evals;
    double[6 * 10] l6x10;
    double[6] rho;
}

/// Choose 4 virtual control points via centroid + 3x3 PCA of 3D landmarks.
void chooseControlPoints(int n, const Vec3* pw, Vec3* cw) {
    Vec3 mean = Vec3(0.0, 0.0, 0.0);
    for (int i = 0; i < n; i++) {
        mean = v3Add(mean, pw[i]);
    }
    double invN = 1.0 / cast(double)n;
    mean = v3Scale(mean, invN);
    cw[0] = mean;

    double[9] cov = 0.0;
    for (int i = 0; i < n; i++) {
        Vec3 d = v3Sub(pw[i], mean);
        cov[0] += d.x * d.x; cov[1] += d.x * d.y; cov[2] += d.x * d.z;
        cov[3] += d.y * d.x; cov[4] += d.y * d.y; cov[5] += d.y * d.z;
        cov[6] += d.z * d.x; cov[7] += d.z * d.y; cov[8] += d.z * d.z;
    }
    for (int i = 0; i < 9; i++) cov[i] *= invN;

    double[9] eigV = 0.0;
    double[3] eigL = 0.0;
    jacobiSymEigen(3, cov.ptr, eigV.ptr, eigL.ptr, 25);

    for (int c = 0; c < 3; c++) {
        double k = sqrt_d(eigL[c] > 1e-9 ? eigL[c] : 1e-9);
        Vec3 axis = Vec3(eigV[0 * 3 + c], eigV[1 * 3 + c], eigV[2 * 3 + c]);
        cw[1 + c] = v3Add(mean, v3Scale(axis, k));
    }
}

/// Compute barycentric coordinates alpha[i][0..3] such that pw[i] = sum_j alpha[i][j] * cw[j].
bool computeBarycentric(int n, const Vec3* pw, const Vec3* cw, double* alphas) {
    // Basis matrix C = [cw1 - cw0, cw2 - cw0, cw3 - cw0]
    double[9] C;
    for (int j = 0; j < 3; j++) {
        Vec3 d = v3Sub(cw[1 + j], cw[0]);
        C[0 * 3 + j] = d.x;
        C[1 * 3 + j] = d.y;
        C[2 * 3 + j] = d.z;
    }

    for (int i = 0; i < n; i++) {
        double[9] A = C;
        Vec3 rhsV = v3Sub(pw[i], cw[0]);
        double[3] rhs = [rhsV.x, rhsV.y, rhsV.z];
        double[3] a123 = [0.0, 0.0, 0.0];
        if (!solveLinearSystem(3, A.ptr, rhs.ptr, a123.ptr)) {
            return false;
        }
        alphas[i * 4 + 1] = a123[0];
        alphas[i * 4 + 2] = a123[1];
        alphas[i * 4 + 3] = a123[2];
        alphas[i * 4 + 0] = 1.0 - (a123[0] + a123[1] + a123[2]);
    }
    return true;
}

/// Assemble 6x10 L matrix and 6-vector rho of squared pairwise world control-point distances.
void computeL6x10AndRho(const Vec3* cw, const double* eigvecs, double* L, double* rho) {
    // Nullspace basis vectors correspond to smallest 4 eigenvalues (columns 0, 1, 2, 3 of eigvecs)
    Vec3[4][4] dv;
    for (int vIdx = 0; vIdx < 4; vIdx++) {
        for (int c = 0; c < 4; c++) {
            dv[vIdx][c] = Vec3(
                eigvecs[(3 * c + 0) * 12 + vIdx],
                eigvecs[(3 * c + 1) * 12 + vIdx],
                eigvecs[(3 * c + 2) * 12 + vIdx]
            );
        }
    }

    static immutable int[2][6] pairs = [
        [0, 1], [0, 2], [0, 3], [1, 2], [1, 3], [2, 3]
    ];

    for (int r = 0; r < 6; r++) {
        int a = pairs[r][0];
        int b = pairs[r][1];
        rho[r] = v3Dist2(cw[a], cw[b]);

        Vec3 d0 = v3Sub(dv[0][a], dv[0][b]);
        Vec3 d1 = v3Sub(dv[1][a], dv[1][b]);
        Vec3 d2 = v3Sub(dv[2][a], dv[2][b]);
        Vec3 d3 = v3Sub(dv[3][a], dv[3][b]);

        double* row = &L[r * 10];
        row[0] = v3Dot(d0, d0);
        row[1] = 2.0 * v3Dot(d0, d1);
        row[2] = v3Dot(d1, d1);
        row[3] = 2.0 * v3Dot(d0, d2);
        row[4] = 2.0 * v3Dot(d1, d2);
        row[5] = v3Dot(d2, d2);
        row[6] = 2.0 * v3Dot(d0, d3);
        row[7] = 2.0 * v3Dot(d1, d3);
        row[8] = 2.0 * v3Dot(d2, d3);
        row[9] = v3Dot(d3, d3);
    }
}

void gaussNewtonBetas(const double* L, const double* rho, double* betas) {
    for (int iter = 0; iter < 6; iter++) {
        double[4 * 4] JtJ = 0.0;
        double[4] Jtr = 0.0;

        for (int r = 0; r < 6; r++) {
            const double* lr = &L[r * 10];
            double b0 = betas[0], b1 = betas[1], b2 = betas[2], b3 = betas[3];
            double pred =
                lr[0] * b0 * b0 + lr[1] * b0 * b1 + lr[2] * b1 * b1 +
                lr[3] * b0 * b2 + lr[4] * b1 * b2 + lr[5] * b2 * b2 +
                lr[6] * b0 * b3 + lr[7] * b1 * b3 + lr[8] * b2 * b3 + lr[9] * b3 * b3;
            double res = rho[r] - pred;

            double[4] jac;
            jac[0] = 2.0 * lr[0] * b0 + lr[1] * b1 + lr[3] * b2 + lr[6] * b3;
            jac[1] = lr[1] * b0 + 2.0 * lr[2] * b1 + lr[4] * b2 + lr[7] * b3;
            jac[2] = lr[3] * b0 + lr[4] * b1 + 2.0 * lr[5] * b2 + lr[8] * b3;
            jac[3] = lr[6] * b0 + lr[7] * b1 + lr[8] * b2 + 2.0 * lr[9] * b3;

            for (int i = 0; i < 4; i++) {
                Jtr[i] += jac[i] * res;
                for (int j = 0; j < 4; j++) {
                    JtJ[i * 4 + j] += jac[i] * jac[j];
                }
            }
        }
        // Levenberg-Marquardt damping for rank-deficient nullspace modes
        for (int i = 0; i < 4; i++) JtJ[i * 4 + i] += 1e-6;

        double[4] delta = [0.0, 0.0, 0.0, 0.0];
        if (!solveLinearSystem(4, JtJ.ptr, Jtr.ptr, delta.ptr)) break;
        for (int i = 0; i < 4; i++) betas[i] += delta[i];
    }
}

/// Align 3D world points pw[i] to camera points pc[i] via Horn/Umeyama polar decomposition of H = sum dc * dw^T.
void estimatePoseFromPoints(int n, const Vec3* pw, const Vec3* pc, Pose3D* pose) {
    Vec3 mw = Vec3(0.0, 0.0, 0.0);
    Vec3 mc = Vec3(0.0, 0.0, 0.0);
    for (int i = 0; i < n; i++) {
        mw = v3Add(mw, pw[i]);
        mc = v3Add(mc, pc[i]);
    }
    double invN = 1.0 / cast(double)n;
    mw = v3Scale(mw, invN);
    mc = v3Scale(mc, invN);

    double[9] H = 0.0;
    for (int i = 0; i < n; i++) {
        Vec3 dw = v3Sub(pw[i], mw);
        Vec3 dc = v3Sub(pc[i], mc);
        H[0] += dc.x * dw.x; H[1] += dc.x * dw.y; H[2] += dc.x * dw.z;
        H[3] += dc.y * dw.x; H[4] += dc.y * dw.y; H[5] += dc.y * dw.z;
        H[6] += dc.z * dw.x; H[7] += dc.z * dw.y; H[8] += dc.z * dw.z;
    }

    // Polar decomposition R = U * V^T using symmetric eigensolver on H^T * H
    double[9] HtH = 0.0;
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) {
            double s = 0.0;
            for (int k = 0; k < 3; k++) s += H[k * 3 + i] * H[k * 3 + j];
            HtH[i * 3 + j] = s;
        }
    }

    double[9] V = 0.0;
    double[3] evals = 0.0;
    jacobiSymEigen(3, HtH.ptr, V.ptr, evals.ptr, 25);

    // U_cols = H * V_cols / sqrt(eval)
    double[9] U = 0.0;
    for (int c = 0; c < 3; c++) {
        double sv = sqrt_d(evals[c] > 1e-12 ? evals[c] : 1e-12);
        for (int r = 0; r < 3; r++) {
            double val = 0.0;
            for (int k = 0; k < 3; k++) val += H[r * 3 + k] * V[k * 3 + c];
            U[r * 3 + c] = val / sv;
        }
    }

    // Orthonormalize U[:, 2] = cross(U[:, 0], U[:, 1]) if degenerate, and ensure det(R) > 0
    double[9] R = 0.0;
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            double s = 0.0;
            for (int k = 0; k < 3; k++) s += U[r * 3 + k] * V[c * 3 + k];
            R[r * 3 + c] = s;
        }
    }

    double detR =
        R[0] * (R[4] * R[8] - R[5] * R[7]) -
        R[1] * (R[3] * R[8] - R[5] * R[6]) +
        R[2] * (R[3] * R[7] - R[4] * R[6]);
    if (detR < 0.0) {
        // Flip sign of smallest singular mode column (column 0 since ascending)
        for (int r = 0; r < 3; r++) U[r * 3 + 0] = -U[r * 3 + 0];
        for (int r = 0; r < 3; r++) {
            for (int c = 0; c < 3; c++) {
                double s = 0.0;
                for (int k = 0; k < 3; k++) s += U[r * 3 + k] * V[c * 3 + k];
                R[r * 3 + c] = s;
            }
        }
    }

    for (int i = 0; i < 9; i++) pose.R[i] = R[i];
    pose.t[0] = mc.x - (R[0] * mw.x + R[1] * mw.y + R[2] * mw.z);
    pose.t[1] = mc.y - (R[3] * mw.x + R[4] * mw.y + R[5] * mw.z);
    pose.t[2] = mc.z - (R[6] * mw.x + R[7] * mw.y + R[8] * mw.z);
}

double evaluateReprojError(
    int n, const Vec3* pw, const double* uObs, const double* vObs,
    double fx, double fy, double cx, double cy, const Pose3D* pose
) {
    double errSum = 0.0;
    for (int i = 0; i < n; i++) {
        double xc = pose.R[0] * pw[i].x + pose.R[1] * pw[i].y + pose.R[2] * pw[i].z + pose.t[0];
        double yc = pose.R[3] * pw[i].x + pose.R[4] * pw[i].y + pose.R[5] * pw[i].z + pose.t[1];
        double zc = pose.R[6] * pw[i].x + pose.R[7] * pw[i].y + pose.R[8] * pw[i].z + pose.t[2];
        if (zc <= 0.05) return 1e12;
        double du = (fx * xc / zc + cx) - uObs[i];
        double dv = (fy * yc / zc + cy) - vObs[i];
        errSum += du * du + dv * dv;
    }
    return errSum / cast(double)n;
}

bool solveEpnp(
    EpnpWorkspace* ws,
    int n,
    const Vec3* pw,
    const double* uObs,
    const double* vObs,
    double fx, double fy, double cx, double cy,
    Pose3D* outPose
) {
    if (n < 4 || n > MAX_PTS) return false;
    chooseControlPoints(n, pw, ws.cw.ptr);
    if (!computeBarycentric(n, pw, ws.cw.ptr, ws.alphas.ptr)) return false;

    for (int i = 0; i < 144; i++) ws.mtm_f[i] = 0.0f;

    for (int i = 0; i < n; i++) {
        float u = cast(float)(uObs[i] - cx);
        float v = cast(float)(vObs[i] - cy);
        float ffx = cast(float)fx;
        float ffy = cast(float)fy;

        float[12] r1;
        float[12] r2;
        for (int j = 0; j < 4; j++) {
            float a = cast(float)ws.alphas[i * 4 + j];
            r1[3 * j + 0] = a * ffx;
            r1[3 * j + 1] = 0.0f;
            r1[3 * j + 2] = -a * u;

            r2[3 * j + 0] = 0.0f;
            r2[3 * j + 1] = a * ffy;
            r2[3 * j + 2] = -a * v;
        }
        simdAccumOuter12(r1.ptr, ws.mtm_f.ptr);
        simdAccumOuter12(r2.ptr, ws.mtm_f.ptr);
    }

    for (int i = 0; i < 144; i++) ws.mtm[i] = cast(double)ws.mtm_f[i];
    jacobiSymEigen(12, ws.mtm.ptr, ws.eigvecs.ptr, ws.evals.ptr, 40);
    computeL6x10AndRho(ws.cw.ptr, ws.eigvecs.ptr, ws.l6x10.ptr, ws.rho.ptr);

    double bestErr = 1e15;
    bool found = false;

    // Evaluate N = 1, 2, 3 nullspace modes and pick best pose after Gauss-Newton beta refinement
    for (int mode = 1; mode <= 3; mode++) {
        double[4] betas = [0.0, 0.0, 0.0, 0.0];
        if (mode == 1) {
            double num = 0.0, den = 0.0;
            for (int r = 0; r < 6; r++) {
                double l0 = ws.l6x10[r * 10 + 0];
                num += l0 * ws.rho[r];
                den += l0 * l0;
            }
            betas[0] = (den > 1e-12 && num > 0.0) ? sqrt_d(num / den) : 1.0;
        } else if (mode == 2) {
            double[3 * 3] A = 0.0;
            double[3] b = 0.0;
            for (int r = 0; r < 6; r++) {
                double l0 = ws.l6x10[r * 10 + 0];
                double l1 = ws.l6x10[r * 10 + 1];
                double l2 = ws.l6x10[r * 10 + 2];
                double[3] row = [l0, l1, l2];
                for (int i = 0; i < 3; i++) {
                    b[i] += row[i] * ws.rho[r];
                    for (int j = 0; j < 3; j++) A[i * 3 + j] += row[i] * row[j];
                }
            }
            for (int i = 0; i < 3; i++) A[i * 3 + i] += 1e-8;
            double[3] sol = [1.0, 0.0, 0.0];
            if (solveLinearSystem(3, A.ptr, b.ptr, sol.ptr)) {
                betas[0] = sol[0] >= 0.0 ? sqrt_d(sol[0]) : sqrt_d(-sol[0]);
                betas[1] = betas[0] > 1e-6 ? sol[1] / (2.0 * betas[0]) : 0.0;
            }
        } else {
            // Mode 3 initialization from 6x6 system on [b00, b01, b11, b02, b12, b22]
            double[36] A = 0.0;
            double[6] b = 0.0;
            for (int r = 0; r < 6; r++) {
                for (int c = 0; c < 6; c++) A[r * 6 + c] = ws.l6x10[r * 10 + c];
                b[r] = ws.rho[r];
            }
            double[6] sol = 0.0;
            if (solveLinearSystem(6, A.ptr, b.ptr, sol.ptr)) {
                betas[0] = sqrt_d(fabs_d(sol[0]));
                if (betas[0] > 1e-6) {
                    betas[1] = sol[1] / (2.0 * betas[0]);
                    betas[2] = sol[3] / (2.0 * betas[0]);
                }
            } else {
                betas[0] = 1.0;
            }
        }

        gaussNewtonBetas(ws.l6x10.ptr, ws.rho.ptr, betas.ptr);

        Vec3[4] cc;
        for (int c = 0; c < 4; c++) {
            cc[c] = Vec3(0.0, 0.0, 0.0);
            for (int k = 0; k < 4; k++) {
                cc[c].x += betas[k] * ws.eigvecs[(3 * c + 0) * 12 + k];
                cc[c].y += betas[k] * ws.eigvecs[(3 * c + 1) * 12 + k];
                cc[c].z += betas[k] * ws.eigvecs[(3 * c + 2) * 12 + k];
            }
        }

        Vec3[MAX_PTS] pc;
        int negZ = 0;
        for (int i = 0; i < n; i++) {
            double a0 = ws.alphas[i * 4 + 0];
            double a1 = ws.alphas[i * 4 + 1];
            double a2 = ws.alphas[i * 4 + 2];
            double a3 = ws.alphas[i * 4 + 3];
            pc[i] = Vec3(
                a0 * cc[0].x + a1 * cc[1].x + a2 * cc[2].x + a3 * cc[3].x,
                a0 * cc[0].y + a1 * cc[1].y + a2 * cc[2].y + a3 * cc[3].y,
                a0 * cc[0].z + a1 * cc[1].z + a2 * cc[2].z + a3 * cc[3].z
            );
            if (pc[i].z < 0.0) negZ++;
        }
        if (negZ > n / 2) {
            for (int i = 0; i < n; i++) {
                pc[i].x = -pc[i].x;
                pc[i].y = -pc[i].y;
                pc[i].z = -pc[i].z;
            }
        }

        Pose3D cand;
        estimatePoseFromPoints(n, pw, pc.ptr, &cand);
        double err = evaluateReprojError(n, pw, uObs, vObs, fx, fy, cx, cy, &cand);
        if (err < bestErr) {
            bestErr = err;
            *outPose = cand;
            found = true;
        }
    }

    return found;
}

/// 4-iteration Gauss-Newton pose refinement on SE(3) using left-perturbation delta = [w, dt].
void refinePoseGN(
    int n, const Vec3* pw, const double* uObs, const double* vObs,
    double fx, double fy, double cx, double cy, Pose3D* pose
) {
    for (int iter = 0; iter < 4; iter++) {
        double[36] JtJ = 0.0;
        double[6] Jtr = 0.0;

        for (int i = 0; i < n; i++) {
            double xc = pose.R[0] * pw[i].x + pose.R[1] * pw[i].y + pose.R[2] * pw[i].z + pose.t[0];
            double yc = pose.R[3] * pw[i].x + pose.R[4] * pw[i].y + pose.R[5] * pw[i].z + pose.t[1];
            double zc = pose.R[6] * pw[i].x + pose.R[7] * pw[i].y + pose.R[8] * pw[i].z + pose.t[2];
            if (zc < 0.05) continue;

            double invZ = 1.0 / zc;
            double invZ2 = invZ * invZ;
            double ru = uObs[i] - (fx * xc * invZ + cx);
            double rv = vObs[i] - (fy * yc * invZ + cy);

            // du/dP_cam = [fx/z, 0, -fx*x/z^2], dv/dP_cam = [0, fy/z, -fy*y/z^2]
            // P_cam_new = (I + [w]x) P_cam + dt => dP_cam = - [P_cam]x w + dt
            double[6] ju = [
                -fx * xc * yc * invZ2,
                fx * (1.0 + xc * xc * invZ2),
                -fx * yc * invZ,
                fx * invZ,
                0.0,
                -fx * xc * invZ2
            ];
            double[6] jv = [
                -fy * (1.0 + yc * yc * invZ2),
                fy * xc * yc * invZ2,
                fy * xc * invZ,
                0.0,
                fy * invZ,
                -fy * yc * invZ2
            ];

            for (int r = 0; r < 6; r++) {
                Jtr[r] += ju[r] * ru + jv[r] * rv;
                for (int c = 0; c < 6; c++) {
                    JtJ[r * 6 + c] += ju[r] * ju[c] + jv[r] * jv[c];
                }
            }
        }
        for (int i = 0; i < 6; i++) JtJ[i * 6 + i] += 1e-4;
        double[6] delta = 0.0;
        if (!solveLinearSystem(6, JtJ.ptr, Jtr.ptr, delta.ptr)) break;

        // Apply small-angle rotation (Rodrigues-like orthonormalized update) + translation
        double wx = delta[0], wy = delta[1], wz = delta[2];
        double[9] dR = [
            1.0, -wz, wy,
            wz, 1.0, -wx,
            -wy, wx, 1.0
        ];
        double[9] newR = 0.0;
        for (int r = 0; r < 3; r++) {
            for (int c = 0; c < 3; c++) {
                newR[r * 3 + c] = dR[r * 3 + 0] * pose.R[0 + c] +
                                  dR[r * 3 + 1] * pose.R[3 + c] +
                                  dR[r * 3 + 2] * pose.R[6 + c];
            }
        }
        // Gram-Schmidt re-orthonormalization of rows
        Vec3 r0 = Vec3(newR[0], newR[1], newR[2]);
        r0 = v3Scale(r0, 1.0 / sqrt_d(v3Dot(r0, r0)));
        Vec3 r1 = Vec3(newR[3], newR[4], newR[5]);
        r1 = v3Sub(r1, v3Scale(r0, v3Dot(r0, r1)));
        r1 = v3Scale(r1, 1.0 / sqrt_d(v3Dot(r1, r1)));
        Vec3 r2 = Vec3(
            r0.y * r1.z - r0.z * r1.y,
            r0.z * r1.x - r0.x * r1.z,
            r0.x * r1.y - r0.y * r1.x
        );
        pose.R[0] = r0.x; pose.R[1] = r0.y; pose.R[2] = r0.z;
        pose.R[3] = r1.x; pose.R[4] = r1.y; pose.R[5] = r1.z;
        pose.R[6] = r2.x; pose.R[7] = r2.y; pose.R[8] = r2.z;
        pose.t[0] += delta[3];
        pose.t[1] += delta[4];
        pose.t[2] += delta[5];
    }
}
