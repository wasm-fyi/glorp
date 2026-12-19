module lqg;

import math_simd;

@nogc nothrow:

enum int NX = 6;
enum int NU = 2;
enum int NY = 2;

struct LqgPlant {
    double[NX][NX] A;
    double[NU][NX] B;
    double[NX][NY] C;
    double[NX][NX] Q_lqr;
    double[NU][NU] R_lqr;
    double[NX][NX] Q_w;  // Process noise covariance
    double[NY][NY] R_v;  // Measurement noise covariance
    double[NX] wStd;
    double[NY] vStd;
}

struct LqgController {
    double[NX][NU] K_lqr;      // Steady-state LQR regulator gain (2x6)
    double[NX][NX] P_lqr;      // Riccati solution
    double[NX][NX] P_est;      // Kalman error covariance P_{k|k}
    double[NY][NX] L_kalman;   // Latest Kalman gain (6x2)
    double[NX] x_hat;          // State estimate
    double[2 * NX][2 * NX] A_cl; // Combined 12x12 estimator-regulator matrix
    double[NX] last_u;
}

LqgPlant create3MassFlexiblePlant() {
    LqgPlant p;
    double dt = 0.025;
    double m1 = 1.2, m2 = 1.0, m3 = 1.4;
    double k12 = 14.0, k23 = 12.0, k0 = 3.5;
    double c12 = 0.65, c23 = 0.55, c0 = 0.35;

    // Continuous state-space -> 2nd-order Taylor discretization I + dt*Ac + 0.5*dt^2*Ac^2
    double[NX][NX] Ac;
    foreach (ref row; Ac) row[] = 0.0;
    // x1' = v1, x2' = v2, x3' = v3
    Ac[0][1] = 1.0;
    Ac[2][3] = 1.0;
    Ac[4][5] = 1.0;
    // m1 * v1' = -(k0 + k12)*x1 - (c0 + c12)*v1 + k12*x2 + c12*v2
    Ac[1][0] = -(k0 + k12) / m1; Ac[1][1] = -(c0 + c12) / m1;
    Ac[1][2] =  k12 / m1;        Ac[1][3] =  c12 / m1;
    // m2 * v2' = k12*x1 + c12*v1 - (k12 + k23)*x2 - (c12 + c23)*v2 + k23*x3 + c23*v3
    Ac[3][0] =  k12 / m2;        Ac[3][1] =  c12 / m2;
    Ac[3][2] = -(k12 + k23) / m2; Ac[3][3] = -(c12 + c23) / m2;
    Ac[3][4] =  k23 / m2;        Ac[3][5] =  c23 / m2;
    // m3 * v3' = k23*x2 + c23*v2 - (k0 + k23)*x3 - (c0 + c23)*v3
    Ac[5][2] =  k23 / m3;        Ac[5][3] =  c23 / m3;
    Ac[5][4] = -(k0 + k23) / m3; Ac[5][5] = -(c0 + c23) / m3;

    double[NX][NX] Ac2;
    mat6Mul(Ac, Ac, Ac2);
    foreach (i; 0 .. NX) {
        foreach (j; 0 .. NX) {
            p.A[i][j] = (i == j ? 1.0 : 0.0) + dt * Ac[i][j] + 0.5 * dt * dt * Ac2[i][j];
        }
    }

    // Control inputs: force u[0] on mass 1, u[1] on mass 3
    double[NU][NX] Bc;
    foreach (ref row; Bc) row[] = 0.0;
    Bc[1][0] = 1.0 / m1;
    Bc[5][1] = 1.0 / m3;
    foreach (i; 0 .. NX) {
        foreach (j; 0 .. NU) {
            double acBc = 0.0;
            foreach (k; 0 .. NX) acBc += Ac[i][k] * Bc[k][j];
            p.B[i][j] = dt * Bc[i][j] + 0.5 * dt * dt * acBc;
        }
    }

    // Partial observation: only x1 and x3 positions are sensed (mass 2 and all velocities hidden)
    foreach (ref row; p.C) row[] = 0.0;
    p.C[0][0] = 1.0;
    p.C[1][4] = 1.0;

    // LQR weights
    foreach (ref row; p.Q_lqr) row[] = 0.0;
    p.Q_lqr[0][0] = 35.0; p.Q_lqr[1][1] = 2.0;
    p.Q_lqr[2][2] = 45.0; p.Q_lqr[3][3] = 2.5;
    p.Q_lqr[4][4] = 35.0; p.Q_lqr[5][5] = 2.0;

    foreach (ref row; p.R_lqr) row[] = 0.0;
    p.R_lqr[0][0] = 0.12;
    p.R_lqr[1][1] = 0.12;

    // Process and measurement noise covariances
    foreach (ref row; p.Q_w) row[] = 0.0;
    double[NX] wS = [0.0015, 0.018, 0.0015, 0.022, 0.0015, 0.018];
    foreach (i; 0 .. NX) {
        p.wStd[i] = wS[i];
        p.Q_w[i][i] = wS[i] * wS[i];
    }

    foreach (ref row; p.R_v) row[] = 0.0;
    p.vStd[0] = 0.012;
    p.vStd[1] = 0.012;
    p.R_v[0][0] = p.vStd[0] * p.vStd[0];
    p.R_v[1][1] = p.vStd[1] * p.vStd[1];

    return p;
}

bool invert2x2(ref const double[2][2] M, ref double[2][2] Inv) {
    double det = M[0][0] * M[1][1] - M[0][1] * M[1][0];
    if (fabs_hw(det) < 1e-15) return false;
    double id = 1.0 / det;
    Inv[0][0] =  M[1][1] * id;
    Inv[0][1] = -M[0][1] * id;
    Inv[1][0] = -M[1][0] * id;
    Inv[1][1] =  M[0][0] * id;
    return true;
}

/// Solves infinite-horizon discrete-time LQR DARE via value iteration
bool solveLqrDare(ref const LqgPlant p, ref LqgController ctrl) {
    double[NX][NX] At;
    mat6Transpose(p.A, At);

    foreach (i; 0 .. NX)
        foreach (j; 0 .. NX)
            ctrl.P_lqr[i][j] = p.Q_lqr[i][j];

    double[NX][NX] PA;
    double[NX][NX] AtPA;
    double[NU][NX] PB;
    double[NX][NU] BtPA;
    double[NU][NU] S;
    double[NU][NU] Sinv;
    double[NX][NU] Knew;

    foreach (iter; 0 .. 180) {
        mat6Mul(ctrl.P_lqr, p.A, PA);
        mat6Mul(At, PA, AtPA);

        // PB = P * B (6x2)
        foreach (i; 0 .. NX) {
            foreach (j; 0 .. NU) {
                double s = 0.0;
                foreach (k; 0 .. NX) s += ctrl.P_lqr[i][k] * p.B[k][j];
                PB[i][j] = s;
            }
        }

        // S = R + B^T * PB (2x2), BtPA = B^T * PA (2x6)
        foreach (i; 0 .. NU) {
            foreach (j; 0 .. NU) {
                double s = p.R_lqr[i][j];
                foreach (k; 0 .. NX) s += p.B[k][i] * PB[k][j];
                S[i][j] = s;
            }
            foreach (j; 0 .. NX) {
                double s = 0.0;
                foreach (k; 0 .. NX) s += p.B[k][i] * PA[k][j];
                BtPA[i][j] = s;
            }
        }

        if (!invert2x2(S, Sinv)) return false;

        // K = S^-1 * B^T * P * A (2x6)
        foreach (i; 0 .. NU) {
            foreach (j; 0 .. NX) {
                Knew[i][j] = Sinv[i][0] * BtPA[0][j] + Sinv[i][1] * BtPA[1][j];
            }
        }

        // P_next = Q + A^T P A - (A^T P B) * K
        double maxDiff = 0.0;
        foreach (i; 0 .. NX) {
            foreach (j; 0 .. NX) {
                double sub = 0.0;
                foreach (u; 0 .. NU) sub += BtPA[u][i] * Knew[u][j];
                double pnext = p.Q_lqr[i][j] + AtPA[i][j] - sub;
                double d = fabs_hw(pnext - ctrl.P_lqr[i][j]);
                if (d > maxDiff) maxDiff = d;
                ctrl.P_lqr[i][j] = pnext;
            }
        }
        ctrl.K_lqr = Knew;
        if (maxDiff < 1e-11 && iter >= 10) break;
    }
    return true;
}

void initKalman(ref LqgController ctrl) {
    ctrl.x_hat[] = 0.0;
    ctrl.last_u[] = 0.0;
    foreach (ref row; ctrl.P_est) row[] = 0.0;
    foreach (i; 0 .. NX) ctrl.P_est[i][i] = 0.25;
}

/// Performs one predict + Joseph-form Kalman measurement update step
bool kalmanStep(ref const LqgPlant p, ref LqgController ctrl, ref const double[NY] y_meas) {
    // 1. Time update (predict): x_pred = A*x_hat + B*last_u
    double[NX] Ax;
    mat6Vec(p.A, ctrl.x_hat, Ax);
    double[NX] x_pred;
    foreach (i; 0 .. NX) {
        x_pred[i] = Ax[i] + p.B[i][0] * ctrl.last_u[0] + p.B[i][1] * ctrl.last_u[1];
    }

    // P_pred = A * P_est * A^T + Q_w
    double[NX][NX] At, AP, P_pred;
    mat6Transpose(p.A, At);
    mat6Mul(p.A, ctrl.P_est, AP);
    mat6Mul(AP, At, P_pred);
    foreach (i; 0 .. NX)
        foreach (j; 0 .. NX)
            P_pred[i][j] += p.Q_w[i][j];

    // 2. Innovation covariance S = C * P_pred * C^T + R_v (2x2)
    double[NY][NX] PCt;
    foreach (i; 0 .. NX) {
        foreach (j; 0 .. NY) {
            double s = 0.0;
            foreach (k; 0 .. NX) s += P_pred[i][k] * p.C[j][k];
            PCt[i][j] = s;
        }
    }

    double[NY][NY] S, Sinv;
    foreach (i; 0 .. NY) {
        foreach (j; 0 .. NY) {
            double s = p.R_v[i][j];
            foreach (k; 0 .. NX) s += p.C[i][k] * PCt[k][j];
            S[i][j] = s;
        }
    }
    if (!invert2x2(S, Sinv)) return false;

    // 3. Kalman gain L = P_pred * C^T * S^-1 (6x2)
    foreach (i; 0 .. NX) {
        ctrl.L_kalman[i][0] = PCt[i][0] * Sinv[0][0] + PCt[i][1] * Sinv[1][0];
        ctrl.L_kalman[i][1] = PCt[i][0] * Sinv[0][1] + PCt[i][1] * Sinv[1][1];
    }

    // 4. State update: x_hat = x_pred + L * (y - C * x_pred)
    double[NY] innov;
    foreach (i; 0 .. NY) {
        double cx = 0.0;
        foreach (k; 0 .. NX) cx += p.C[i][k] * x_pred[k];
        innov[i] = y_meas[i] - cx;
    }
    foreach (i; 0 .. NX) {
        ctrl.x_hat[i] = x_pred[i] + ctrl.L_kalman[i][0] * innov[0] + ctrl.L_kalman[i][1] * innov[1];
    }

    // 5. Joseph-stabilized covariance update: P_est = (I - L*C)*P_pred*(I - L*C)^T + L*R_v*L^T
    double[NX][NX] I_LC, I_LC_T, tmp, P_new;
    foreach (i; 0 .. NX) {
        foreach (j; 0 .. NX) {
            double lc = ctrl.L_kalman[i][0] * p.C[0][j] + ctrl.L_kalman[i][1] * p.C[1][j];
            I_LC[i][j] = (i == j ? 1.0 : 0.0) - lc;
        }
    }
    mat6Transpose(I_LC, I_LC_T);
    mat6Mul(I_LC, P_pred, tmp);
    mat6Mul(tmp, I_LC_T, P_new);

    foreach (i; 0 .. NX) {
        foreach (j; 0 .. NX) {
            double lr0 = ctrl.L_kalman[i][0] * p.R_v[0][0] + ctrl.L_kalman[i][1] * p.R_v[1][0];
            double lr1 = ctrl.L_kalman[i][0] * p.R_v[0][1] + ctrl.L_kalman[i][1] * p.R_v[1][1];
            ctrl.P_est[i][j] = P_new[i][j] + lr0 * ctrl.L_kalman[j][0] + lr1 * ctrl.L_kalman[j][1];
        }
    }
    return true;
}

/// Assembles the combined 12x12 LQG closed-loop estimator-regulator matrix
void assembleAugmentedClosedLoop(ref const LqgPlant p, ref LqgController ctrl) {
    // Top-left: A, Top-right: -B*K
    // Bottom-left: L*C*A, Bottom-right: A - B*K - L*C*A
    double[NX][NX] BK, LCA;
    foreach (i; 0 .. NX) {
        foreach (j; 0 .. NX) {
            BK[i][j] = p.B[i][0] * ctrl.K_lqr[0][j] + p.B[i][1] * ctrl.K_lqr[1][j];
            double ca0 = 0.0, ca1 = 0.0;
            foreach (k; 0 .. NX) {
                ca0 += p.C[0][k] * p.A[k][j];
                ca1 += p.C[1][k] * p.A[k][j];
            }
            LCA[i][j] = ctrl.L_kalman[i][0] * ca0 + ctrl.L_kalman[i][1] * ca1;
        }
    }
    foreach (i; 0 .. NX) {
        foreach (j; 0 .. NX) {
            ctrl.A_cl[i][j] = p.A[i][j];
            ctrl.A_cl[i][NX + j] = -BK[i][j];
            ctrl.A_cl[NX + i][j] = LCA[i][j];
            ctrl.A_cl[NX + i][NX + j] = p.A[i][j] - BK[i][j] - LCA[i][j];
        }
    }
}
