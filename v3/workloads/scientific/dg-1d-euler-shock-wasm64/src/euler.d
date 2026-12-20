module euler;

import math_det;

@nogc nothrow:

enum double GAMMA = 1.4;
enum double GM1 = GAMMA - 1.0;
enum double INV_GM1 = 1.0 / GM1;
enum double RHO_FLOOR = 1.0e-10;
enum double P_FLOOR = 1.0e-10;

struct Cons {
    double rho;
    double mom;
    double eng;
}

struct Prim {
    double rho;
    double u;
    double p;
    double c;
    double H;
}

Cons primToCons(double rho, double u, double p) pure @safe {
    Cons U;
    U.rho = rho;
    U.mom = rho * u;
    U.eng = p * INV_GM1 + 0.5 * rho * u * u;
    return U;
}

Prim consToPrim(Cons U) pure @safe {
    Prim W;
    double rho = detMax(U.rho, RHO_FLOOR);
    double invRho = 1.0 / rho;
    double u = U.mom * invRho;
    double kin = 0.5 * rho * u * u;
    double p = detMax(GM1 * (U.eng - kin), P_FLOOR);
    double c = detSqrt(GAMMA * p * invRho);
    double H = (U.eng + p) * invRho;
    W.rho = rho;
    W.u = u;
    W.p = p;
    W.c = c;
    W.H = H;
    return W;
}

double pressureFromCons(Cons U) pure @safe {
    if (U.rho <= RHO_FLOOR) return -1.0;
    double ke = 0.5 * (U.mom * U.mom) / U.rho;
    return GM1 * (U.eng - ke);
}

Cons physicalFlux(Cons U) pure @safe {
    Prim W = consToPrim(U);
    Cons F;
    F.rho = U.mom;
    F.mom = U.mom * W.u + W.p;
    F.eng = (U.eng + W.p) * W.u;
    return F;
}

// Compute exact left (L) and right (R) eigenvector matrices of the 1D Euler
// flux Jacobian A(U) = dF/dU at state U, satisfying L * R = I.
void computeEigenMatrices(Cons U, out double[3][3] L, out double[3][3] R) pure @safe {
    Prim W = consToPrim(U);
    double u = W.u;
    double c = W.c;
    double H = W.H;
    double b1 = GM1 / (c * c);
    double b2 = 0.5 * u * u * b1;

    // Right eigenvectors as columns of R:
    // r1 = [1, u - c, H - u*c]^T
    // r2 = [1, u,     0.5*u^2]^T
    // r3 = [1, u + c, H + u*c]^T
    R[0][0] = 1.0;       R[0][1] = 1.0;         R[0][2] = 1.0;
    R[1][0] = u - c;     R[1][1] = u;           R[1][2] = u + c;
    R[2][0] = H - u * c; R[2][1] = 0.5 * u * u; R[2][2] = H + u * c;

    // Left eigenvectors as rows of L (inverse of R):
    double uc = u / c;
    double inv2c = 0.5 / c;
    L[0][0] = 0.5 * (b2 + uc);   L[0][1] = -0.5 * (b1 * u + 1.0 / c); L[0][2] = 0.5 * b1;
    L[1][0] = 1.0 - b2;          L[1][1] = b1 * u;                    L[1][2] = -b1;
    L[2][0] = 0.5 * (b2 - uc);   L[2][1] = -0.5 * (b1 * u - 1.0 / c); L[2][2] = 0.5 * b1;
    // suppress unused var warning if any
    cast(void)inv2c;
}

// HLLC Riemann flux (Toro, Spruce, Speares 1994) with Roe-Davis wave speeds.
Cons fluxHLLC(Cons UL, Cons UR) pure @safe {
    Prim WL = consToPrim(UL);
    Prim WR = consToPrim(UR);

    double sRhoL = detSqrt(WL.rho);
    double sRhoR = detSqrt(WR.rho);
    double invDen = 1.0 / (sRhoL + sRhoR);

    double uRoe = (sRhoL * WL.u + sRhoR * WR.u) * invDen;
    double HRoe = (sRhoL * WL.H + sRhoR * WR.H) * invDen;
    double c2Roe = detMax(GM1 * (HRoe - 0.5 * uRoe * uRoe), P_FLOOR);
    double cRoe = detSqrt(c2Roe);

    double SL = detMin(WL.u - WL.c, uRoe - cRoe);
    double SR = detMax(WR.u + WR.c, uRoe + cRoe);

    if (SL >= 0.0) {
        return physicalFlux(UL);
    }
    if (SR <= 0.0) {
        return physicalFlux(UR);
    }

    double num = WR.p - WL.p + WL.rho * WL.u * (SL - WL.u) - WR.rho * WR.u * (SR - WR.u);
    double den = WL.rho * (SL - WL.u) - WR.rho * (SR - WR.u);
    double Sstar = (detFabs(den) > 1.0e-14) ? (num / den) : uRoe;

    if (Sstar >= 0.0) {
        Cons FL = physicalFlux(UL);
        double fac = WL.rho * (SL - WL.u) / (SL - Sstar);
        Cons UstarL;
        UstarL.rho = fac;
        UstarL.mom = fac * Sstar;
        UstarL.eng = fac * (UL.eng / WL.rho + (Sstar - WL.u) * (Sstar + WL.p / (WL.rho * (SL - WL.u))));

        Cons F;
        F.rho = FL.rho + SL * (UstarL.rho - UL.rho);
        F.mom = FL.mom + SL * (UstarL.mom - UL.mom);
        F.eng = FL.eng + SL * (UstarL.eng - UL.eng);
        return F;
    } else {
        Cons FR = physicalFlux(UR);
        double fac = WR.rho * (SR - WR.u) / (SR - Sstar);
        Cons UstarR;
        UstarR.rho = fac;
        UstarR.mom = fac * Sstar;
        UstarR.eng = fac * (UR.eng / WR.rho + (Sstar - WR.u) * (Sstar + WR.p / (WR.rho * (SR - WR.u))));

        Cons F;
        F.rho = FR.rho + SR * (UstarR.rho - UR.rho);
        F.mom = FR.mom + SR * (UstarR.mom - UR.mom);
        F.eng = FR.eng + SR * (UstarR.eng - UR.eng);
        return F;
    }
}

// Roe's approximate Riemann solver with Harten-Hyman entropy fix.
Cons fluxRoe(Cons UL, Cons UR) pure @safe {
    Prim WL = consToPrim(UL);
    Prim WR = consToPrim(UR);
    Cons FL = physicalFlux(UL);
    Cons FR = physicalFlux(UR);

    double sL = detSqrt(WL.rho);
    double sR = detSqrt(WR.rho);
    double invDen = 1.0 / (sL + sR);

    double u = (sL * WL.u + sR * WR.u) * invDen;
    double H = (sL * WL.H + sR * WR.H) * invDen;
    double c2 = detMax(GM1 * (H - 0.5 * u * u), P_FLOOR);
    double c = detSqrt(c2);

    // Conserved jumps
    double d0 = UR.rho - UL.rho;
    double d1 = UR.mom - UL.mom;
    double d2 = UR.eng - UL.eng;

    // Characteristic wave strengths alpha = L_roe * dU
    double b1 = GM1 / c2;
    double b2 = 0.5 * u * u * b1;
    double a2 = (1.0 - b2) * d0 + b1 * u * d1 - b1 * d2;
    double a1 = 0.5 * ((b2 + u / c) * d0 - (b1 * u + 1.0 / c) * d1 + b1 * d2);
    double a3 = d0 - a1 - a2;

    // Eigenvalues with Harten entropy fix for acoustic waves
    double l1 = detFabs(u - c);
    double l2 = detFabs(u);
    double l3 = detFabs(u + c);

    double eps1 = detMax(0.0, 2.0 * ((WR.u - WR.c) - (WL.u - WL.c)));
    if (l1 < eps1 && eps1 > 1.0e-12) {
        l1 = 0.5 * (l1 * l1 / eps1 + eps1);
    }
    double eps3 = detMax(0.0, 2.0 * ((WR.u + WR.c) - (WL.u + WL.c)));
    if (l3 < eps3 && eps3 > 1.0e-12) {
        l3 = 0.5 * (l3 * l3 / eps3 + eps3);
    }

    // Dissipation D = sum_k |lambda_k| * alpha_k * r_k
    double w1 = l1 * a1;
    double w2 = l2 * a2;
    double w3 = l3 * a3;

    double diss0 = w1 + w2 + w3;
    double diss1 = w1 * (u - c) + w2 * u + w3 * (u + c);
    double diss2 = w1 * (H - u * c) + w2 * (0.5 * u * u) + w3 * (H + u * c);

    Cons F;
    F.rho = 0.5 * (FL.rho + FR.rho - diss0);
    F.mom = 0.5 * (FL.mom + FR.mom - diss1);
    F.eng = 0.5 * (FL.eng + FR.eng - diss2);
    return F;
}
