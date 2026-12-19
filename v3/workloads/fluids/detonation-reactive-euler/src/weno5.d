module weno5;

import math_det;
import eos;

nothrow @nogc:

// ----------------------------------------------------------------------------
// 5th-Order WENO-Z Reconstruction (Borges, Carmona, Costa, Don 2008)
// Reconstructs left interface value q_{i+1/2}^- from 5-point stencil
// (v0, v1, v2, v3, v4) = (q_{i-2}, q_{i-1}, q_i, q_{i+1}, q_{i+2}).
// For right interface value q_{i+1/2}^+, pass reversed stencil
// (q_{i+3}, q_{i+2}, q_{i+1}, q_i, q_{i-1}).
// ----------------------------------------------------------------------------
pragma(inline, true)
float weno5Z(float v0, float v1, float v2, float v3, float v4) {
    // 3rd-order candidate polynomials at i + 1/2
    float p0 = ( 2.0f * v0 - 7.0f * v1 + 11.0f * v2) * 0.16666667f;
    float p1 = (-1.0f * v1 + 5.0f * v2 +  2.0f * v3) * 0.16666667f;
    float p2 = ( 2.0f * v2 + 5.0f * v3 -  1.0f * v4) * 0.16666667f;

    // Jiang-Shu smoothness indicators beta_k
    float d0a = v0 - 2.0f * v1 + v2;
    float d0b = v0 - 4.0f * v1 + 3.0f * v2;
    float b0  = 1.08333333f * d0a * d0a + 0.25f * d0b * d0b;

    float d1a = v1 - 2.0f * v2 + v3;
    float d1b = v1 - v3;
    float b1  = 1.08333333f * d1a * d1a + 0.25f * d1b * d1b;

    float d2a = v2 - 2.0f * v3 + v4;
    float d2b = 3.0f * v2 - 4.0f * v3 + v4;
    float b2  = 1.08333333f * d2a * d2a + 0.25f * d2b * d2b;

    // WENO-Z global smoothness indicator tau5 = |b0 - b2|
    float tau5 = fabsf_det(b0 - b2);
    const float eps = 1.0e-6f;
    float r0 = tau5 / (b0 + eps);
    float r1 = tau5 / (b1 + eps);
    float r2 = tau5 / (b2 + eps);

    float a0 = 0.1f * (1.0f + r0 * r0);
    float a1 = 0.6f * (1.0f + r1 * r1);
    float a2 = 0.3f * (1.0f + r2 * r2);

    float invSum = 1.0f / (a0 + a1 + a2);
    return (a0 * p0 + a1 * p1 + a2 * p2) * invSum;
}

// Reconstruct full primitive state on left/right side of interface with positivity guard
Prim weno5ReconstructPrim(
    const Prim w0, const Prim w1, const Prim w2, const Prim w3, const Prim w4
) {
    Prim outW;
    outW.r = weno5Z(w0.r, w1.r, w2.r, w3.r, w4.r);
    outW.u = weno5Z(w0.u, w1.u, w2.u, w3.u, w4.u);
    outW.v = weno5Z(w0.v, w1.v, w2.v, w3.v, w4.v);
    outW.p = weno5Z(w0.p, w1.p, w2.p, w3.p, w4.p);
    outW.Z = weno5Z(w0.Z, w1.Z, w2.Z, w3.Z, w4.Z);

    // Fallback to TVD-safe cell center if high-order reconstruction undershoots positivity
    if (outW.r <= RHO_MIN * 2.0f || outW.p <= P_MIN * 2.0f) {
        outW = w2;
    }
    if (outW.Z < 0.0f) outW.Z = 0.0f;
    else if (outW.Z > 1.0f) outW.Z = 1.0f;
    return outW;
}

// ----------------------------------------------------------------------------
// HLLC Approximate Riemann Solver (Toro 1994) for Reactive Euler Equations
// Solves along normal direction (normalX = 1 for X-flux, normalX = 0 for Y-flux).
// Resolves shock, contact/shear wave, and reactant mass-fraction jump accurately.
// ----------------------------------------------------------------------------
Cons hllcFlux(const Prim WL, const Prim WR, bool isX) {
    // Rotate velocities into (normal vn, tangential vt)
    float vnL = isX ? WL.u : WL.v;
    float vtL = isX ? WL.v : WL.u;
    float vnR = isX ? WR.u : WR.v;
    float vtR = isX ? WR.v : WR.u;

    float cL = soundSpeed(WL);
    float cR = soundSpeed(WR);

    // Roe-averaged wave speed estimates (Einfeldt / Davis)
    float sL = fminf_det(vnL - cL, vnR - cR);
    float sR = fmaxf_det(vnL + cL, vnR + cR);

    // Total energy per unit volume
    float EL = WL.p * INV_GM1 + 0.5f * WL.r * (vnL * vnL + vtL * vtL) + WL.r * HEAT_Q * WL.Z;
    float ER = WR.p * INV_GM1 + 0.5f * WR.r * (vnR * vnR + vtR * vtR) + WR.r * HEAT_Q * WR.Z;

    // Physical fluxes F_L and F_R in rotated frame
    float fL0 = WL.r * vnL;
    float fL1 = WL.r * vnL * vnL + WL.p;
    float fL2 = WL.r * vnL * vtL;
    float fL3 = vnL * (EL + WL.p);
    float fL4 = WL.r * vnL * WL.Z;

    float fR0 = WR.r * vnR;
    float fR1 = WR.r * vnR * vnR + WR.p;
    float fR2 = WR.r * vnR * vtR;
    float fR3 = vnR * (ER + WR.p);
    float fR4 = WR.r * vnR * WR.Z;

    float flx0, flx1, flx2, flx3, flx4;

    if (sL >= 0.0f) {
        flx0 = fL0; flx1 = fL1; flx2 = fL2; flx3 = fL3; flx4 = fL4;
    } else if (sR <= 0.0f) {
        flx0 = fR0; flx1 = fR1; flx2 = fR2; flx3 = fR3; flx4 = fR4;
    } else {
        // Contact wave speed S*
        float num = WR.p - WL.p + WL.r * vnL * (sL - vnL) - WR.r * vnR * (sR - vnR);
        float den = WL.r * (sL - vnL) - WR.r * (sR - vnR);
        if (fabsf_det(den) < 1.0e-7f) {
            // HLL fallback if denominator is degenerate
            float invDS = 1.0f / fmaxf_det(sR - sL, 1.0e-6f);
            flx0 = (sR * fL0 - sL * fR0 + sL * sR * (WR.r - WL.r)) * invDS;
            flx1 = (sR * fL1 - sL * fR1 + sL * sR * (WR.r * vnR - WL.r * vnL)) * invDS;
            flx2 = (sR * fL2 - sL * fR2 + sL * sR * (WR.r * vtR - WL.r * vtL)) * invDS;
            flx3 = (sR * fL3 - sL * fR3 + sL * sR * (ER - EL)) * invDS;
            flx4 = (sR * fL4 - sL * fR4 + sL * sR * (WR.r * WR.Z - WL.r * WL.Z)) * invDS;
        } else {
            float sStar = num / den;
            if (sStar >= 0.0f) {
                float factor = WL.r * (sL - vnL) / fminf_det(sL - sStar, -1.0e-6f);
                float uS0 = factor;
                float uS1 = factor * sStar;
                float uS2 = factor * vtL;
                float uS3 = factor * (EL / WL.r + (sStar - vnL) * (sStar + WL.p / (WL.r * (sL - vnL))));
                float uS4 = factor * WL.Z;

                flx0 = fL0 + sL * (uS0 - WL.r);
                flx1 = fL1 + sL * (uS1 - WL.r * vnL);
                flx2 = fL2 + sL * (uS2 - WL.r * vtL);
                flx3 = fL3 + sL * (uS3 - EL);
                flx4 = fL4 + sL * (uS4 - WL.r * WL.Z);
            } else {
                float factor = WR.r * (sR - vnR) / fmaxf_det(sR - sStar, 1.0e-6f);
                float uS0 = factor;
                float uS1 = factor * sStar;
                float uS2 = factor * vtR;
                float uS3 = factor * (ER / WR.r + (sStar - vnR) * (sStar + WR.p / (WR.r * (sR - vnR))));
                float uS4 = factor * WR.Z;

                flx0 = fR0 + sR * (uS0 - WR.r);
                flx1 = fR1 + sR * (uS1 - WR.r * vnR);
                flx2 = fR2 + sR * (uS2 - WR.r * vtR);
                flx3 = fR3 + sR * (uS3 - ER);
                flx4 = fR4 + sR * (uS4 - WR.r * WR.Z);
            }
        }
    }

    // Rotate fluxes back to lab (x, y) coordinates
    Cons F;
    F.r = flx0;
    if (isX) {
        F.ru = flx1;
        F.rv = flx2;
    } else {
        F.ru = flx2;
        F.rv = flx1;
    }
    F.rE = flx3;
    F.rZ = flx4;
    return F;
}
