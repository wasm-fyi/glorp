module eos;

import math_det;

nothrow @nogc:

// Canonical gaseous detonation thermodynamic constants (Bourlioux-Majda / Quirk)
enum float GAMMA      = 1.2f;
enum float GAMMA_M1   = 0.2f;       // gamma - 1
enum float INV_GM1    = 5.0f;       // 1 / (gamma - 1)
enum float HEAT_Q     = 22.0f;      // Dimensionless chemical heat release Q
enum float ACT_EA     = 14.0f;      // Dimensionless activation energy E_a
enum float ARRH_A     = 85.0f;      // Pre-exponential Arrhenius rate factor A
enum float T_IGN      = 1.15f;      // Induction cutoff temperature
enum float RHO_MIN    = 1.0e-4f;
enum float P_MIN      = 1.0e-4f;

// Ambient unburned gas ahead of the detonation front
enum float RHO_0      = 1.0f;
enum float P_0        = 1.0f;
enum float Z_0        = 1.0f;

// 5-component conservative state vector U = (rho, rho*u, rho*v, rho*E, rho*Z)
struct Cons {
    float r;
    float ru;
    float rv;
    float rE;
    float rZ;
}

// 5-component primitive state vector W = (rho, u, v, p, Z)
struct Prim {
    float r;
    float u;
    float v;
    float p;
    float Z;
}

// Chapman-Jouguet and von Neumann analytical wave parameters
struct CJParams {
    float c0;       // Ambient sound speed
    float machCJ;   // Chapman-Jouguet Mach number
    float speedCJ;  // Detonation speed D_CJ
    float rhoVN;    // von Neumann spike density
    float pVN;      // von Neumann spike pressure
    float uVN;      // Post-shock lab-frame particle velocity
    float rhoCJ;    // Equilibrium CJ density (Z = 0)
    float pCJ;      // Equilibrium CJ pressure (Z = 0)
    float uCJ;      // Equilibrium CJ lab-frame velocity
}

pragma(inline, true)
Prim consToPrim(const Cons U) {
    Prim W;
    float r = fmaxf_det(U.r, RHO_MIN);
    float invR = 1.0f / r;
    float u = U.ru * invR;
    float v = U.rv * invR;
    float Z = U.rZ * invR;
    if (Z < 0.0f) Z = 0.0f;
    else if (Z > 1.0f) Z = 1.0f;
    float ke = 0.5f * r * (u * u + v * v);
    float eint = U.rE - ke - r * HEAT_Q * Z;
    float p = fmaxf_det(GAMMA_M1 * eint, P_MIN);
    W.r = r;
    W.u = u;
    W.v = v;
    W.p = p;
    W.Z = Z;
    return W;
}

pragma(inline, true)
Cons primToCons(const Prim W) {
    Cons U;
    float r = fmaxf_det(W.r, RHO_MIN);
    float p = fmaxf_det(W.p, P_MIN);
    float Z = W.Z;
    if (Z < 0.0f) Z = 0.0f;
    else if (Z > 1.0f) Z = 1.0f;
    U.r = r;
    U.ru = r * W.u;
    U.rv = r * W.v;
    U.rE = p * INV_GM1 + 0.5f * r * (W.u * W.u + W.v * W.v) + r * HEAT_Q * Z;
    U.rZ = r * Z;
    return U;
}

pragma(inline, true)
float soundSpeed(const Prim W) {
    return sqrtf_det(GAMMA * W.p / W.r);
}

pragma(inline, true)
float temperature(const Prim W) {
    return W.p / W.r;
}

// Compute exact Rankine-Hugoniot Chapman-Jouguet and von Neumann spike states
CJParams computeCJParams() {
    CJParams cj;
    cj.c0 = sqrtf_det(GAMMA * P_0 / RHO_0);
    // alpha = (gamma^2 - 1) * Q / (2 * c0^2)
    float alpha = ((GAMMA * GAMMA - 1.0f) * HEAT_Q) / (2.0f * cj.c0 * cj.c0);
    cj.machCJ = sqrtf_det(1.0f + alpha) + sqrtf_det(alpha);
    cj.speedCJ = cj.machCJ * cj.c0;
    float M2 = cj.machCJ * cj.machCJ;

    // von Neumann non-reacting shock jump at Mach = M_CJ
    float gp1 = GAMMA + 1.0f;
    float gm1 = GAMMA - 1.0f;
    cj.rhoVN = RHO_0 * (gp1 * M2) / (gm1 * M2 + 2.0f);
    cj.pVN   = P_0 * (1.0f + (2.0f * GAMMA / gp1) * (M2 - 1.0f));
    cj.uVN   = cj.speedCJ * (1.0f - RHO_0 / cj.rhoVN);

    // Equilibrium CJ state (sonic plane behind reaction zone, Z = 0)
    cj.pCJ   = P_0 * (1.0f + GAMMA * M2) / gp1;
    cj.rhoCJ = RHO_0 * (gp1 * GAMMA * M2) / (GAMMA * (1.0f + GAMMA * M2));
    if (cj.rhoCJ < RHO_0 * 1.1f) cj.rhoCJ = RHO_0 * 1.65f;
    cj.uCJ   = cj.speedCJ * (1.0f - RHO_0 / cj.rhoCJ);
    return cj;
}
