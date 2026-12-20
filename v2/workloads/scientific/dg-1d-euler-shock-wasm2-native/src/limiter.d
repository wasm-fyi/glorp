module limiter;

import basis;
import euler;
import math_det;

@nogc nothrow:

// Standard 3-argument minmod
double minmod3(double a, double b, double c) pure @safe {
    if (a > 0.0 && b > 0.0 && c > 0.0) {
        return detMin3(a, b, c);
    } else if (a < 0.0 && b < 0.0 && c < 0.0) {
        return detMax3(a, b, c);
    }
    return 0.0;
}

// Cockburn-Shu TVB modified minmod: preserves smooth extrema when |a| <= M * dx^2.
double tvbMinmod(double a, double b, double c, double mh2, out bool modified) pure @safe {
    if (detFabs(a) <= mh2) {
        modified = false;
        return a;
    }
    double m = minmod3(a, b, c);
    modified = (detFabs(m - a) > 1.0e-12);
    return m;
}

// Apply characteristic-wise Cockburn-Shu TVB slope limiter followed by
// Zhang-Shu positivity-preserving limiter on all interior cells.
// State layout: u[cell][var][mode], var in 0..2 (rho, mom, eng).
int applyTVBAndPositivityLimiter(
    ref double[MAX_MODES][3][200] u,
    int nCells,
    int nModes,
    double dx,
    double tvbM,
    bool reflectiveBC,
    const ref BasisTables tbl
) pure @safe {
    if (nModes <= 1) return 0;

    int troubledCount = 0;
    double mh2 = tvbM * dx * dx;

    // Snapshot cell averages (mode 0) so neighbor differences are synchronous
    double[3][200] avg;
    for (int j = 0; j < nCells; j++) {
        avg[j][0] = u[j][0][0];
        avg[j][1] = u[j][1][0];
        avg[j][2] = u[j][2][0];
    }

    for (int j = 0; j < nCells; j++) {
        double[3] uBar = avg[j];
        double[3] uLeftAvg;
        double[3] uRightAvg;

        if (j > 0) {
            uLeftAvg = avg[j - 1];
        } else {
            uLeftAvg = avg[0];
            if (reflectiveBC) uLeftAvg[1] = -uLeftAvg[1];
        }
        if (j < nCells - 1) {
            uRightAvg = avg[j + 1];
        } else {
            uRightAvg = avg[nCells - 1];
            if (reflectiveBC) uRightAvg[1] = -uRightAvg[1];
        }

        // Boundary deviations from cell mean:
        // u_tilde_right = u_j(+1) - u_bar_j = sum_{k>=1} u_{j,k}
        // u_tilde_left  = u_bar_j - u_j(-1) = -sum_{k>=1} (-1)^k u_{j,k}
        double[3] tildeR = [0.0, 0.0, 0.0];
        double[3] tildeL = [0.0, 0.0, 0.0];
        for (int v = 0; v < 3; v++) {
            double sR = 0.0;
            double sL = 0.0;
            for (int k = 1; k < nModes; k++) {
                sR += u[j][v][k];
                sL -= PHI_LEFT[k] * u[j][v][k];
            }
            tildeR[v] = sR;
            tildeL[v] = sL;
        }

        double[3] dPlus;
        double[3] dMinus;
        for (int v = 0; v < 3; v++) {
            dPlus[v] = uRightAvg[v] - uBar[v];
            dMinus[v] = uBar[v] - uLeftAvg[v];
        }

        Cons cellAvg = Cons(uBar[0], uBar[1], uBar[2]);
        double[3][3] L;
        double[3][3] R;
        computeEigenMatrices(cellAvg, L, R);

        // Project onto characteristic variables
        double[3] cTildeR;
        double[3] cTildeL;
        double[3] cDPlus;
        double[3] cDMinus;
        for (int r = 0; r < 3; r++) {
            cTildeR[r] = L[r][0] * tildeR[0] + L[r][1] * tildeR[1] + L[r][2] * tildeR[2];
            cTildeL[r] = L[r][0] * tildeL[0] + L[r][1] * tildeL[1] + L[r][2] * tildeL[2];
            cDPlus[r]  = L[r][0] * dPlus[0]  + L[r][1] * dPlus[1]  + L[r][2] * dPlus[2];
            cDMinus[r] = L[r][0] * dMinus[0] + L[r][1] * dMinus[1] + L[r][2] * dMinus[2];
        }

        double[3] cModR;
        double[3] cModL;
        bool cellTroubled = false;
        for (int r = 0; r < 3; r++) {
            bool mR = false;
            bool mL = false;
            cModR[r] = tvbMinmod(cTildeR[r], cDPlus[r], cDMinus[r], mh2, mR);
            cModL[r] = tvbMinmod(cTildeL[r], cDPlus[r], cDMinus[r], mh2, mL);
            if (mR || mL) cellTroubled = true;
        }

        if (cellTroubled) {
            troubledCount++;
            // Reconstruct limited linear slope in physical variables:
            // u_1_limited = 0.5 * R * (cModR + cModL), and zero modes k >= 2
            double[3] cSlope;
            for (int r = 0; r < 3; r++) {
                cSlope[r] = 0.5 * (cModR[r] + cModL[r]);
            }
            for (int v = 0; v < 3; v++) {
                u[j][v][1] = R[v][0] * cSlope[0] + R[v][1] * cSlope[1] + R[v][2] * cSlope[2];
                for (int k = 2; k < nModes; k++) {
                    u[j][v][k] = 0.0;
                }
            }
        }

        // Zhang-Shu positivity-preserving limiter on 4-point Gauss-Lobatto nodes
        double rhoBar = u[j][0][0];
        double epsRho = detMin(1.0e-8, 0.5 * rhoBar);
        double minRho = rhoBar;
        for (int q = 0; q < NGL; q++) {
            double rhoQ = rhoBar;
            for (int k = 1; k < nModes; k++) {
                rhoQ += u[j][0][k] * tbl.phiLobatto[q][k];
            }
            if (rhoQ < minRho) minRho = rhoQ;
        }
        if (minRho < epsRho && (rhoBar - minRho) > 1.0e-14) {
            double theta1 = (rhoBar - epsRho) / (rhoBar - minRho);
            if (theta1 < 0.0) theta1 = 0.0;
            if (theta1 > 1.0) theta1 = 1.0;
            for (int k = 1; k < nModes; k++) {
                u[j][0][k] *= theta1;
            }
        }

        // Pressure positivity at Gauss-Lobatto nodes
        Cons Ubar = Cons(u[j][0][0], u[j][1][0], u[j][2][0]);
        double pBar = pressureFromCons(Ubar);
        double epsP = detMin(1.0e-8, 0.5 * detMax(pBar, 1.0e-10));
        double theta2 = 1.0;
        for (int q = 0; q < NGL; q++) {
            Cons Uq = Ubar;
            for (int k = 1; k < nModes; k++) {
                double pk = tbl.phiLobatto[q][k];
                Uq.rho += u[j][0][k] * pk;
                Uq.mom += u[j][1][k] * pk;
                Uq.eng += u[j][2][k] * pk;
            }
            double pq = pressureFromCons(Uq);
            if (pq < epsP) {
                // Bisection for largest t in [0, 1] such that p((1-t)*Ubar + t*Uq) >= epsP
                double lo = 0.0;
                double hi = 1.0;
                for (int iter = 0; iter < 24; iter++) {
                    double mid = 0.5 * (lo + hi);
                    Cons Um;
                    Um.rho = Ubar.rho + mid * (Uq.rho - Ubar.rho);
                    Um.mom = Ubar.mom + mid * (Uq.mom - Ubar.mom);
                    Um.eng = Ubar.eng + mid * (Uq.eng - Ubar.eng);
                    if (pressureFromCons(Um) >= epsP) {
                        lo = mid;
                    } else {
                        hi = mid;
                    }
                }
                if (lo < theta2) theta2 = lo;
            }
        }
        if (theta2 < 1.0) {
            for (int v = 0; v < 3; v++) {
                for (int k = 1; k < nModes; k++) {
                    u[j][v][k] *= theta2;
                }
            }
        }
    }

    return troubledCount;
}
