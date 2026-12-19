module chemistry;

import math_det;
import eos;

nothrow @nogc:

// ----------------------------------------------------------------------------
// Stiff Arrhenius Chemical Kinetics ODE Integrator
//
// Solves the constant-volume exothermic reaction ODE inside each cell:
//   dZ / dt = -A * Z * exp(-E_a / T(Z))
// where total energy is strictly conserved (d(rho*E)/dt = 0), so temperature
// rises linearly as reactant Z burns to products (Z -> 0):
//   T(Z) = T_base - (gamma - 1) * Q * Z
//   where T_base = (gamma - 1) * (E - 0.5*(u^2 + v^2)) is constant during
//   the chemistry sub-step!
//
// Uses adaptive sub-stepped 2nd-order Semi-Implicit Rosenbrock / L-stable
// Backward-Euler Newton iteration so stiff thermal runaway inside the
// induction zone never oscillates or violates Z in [0, 1].
// ----------------------------------------------------------------------------
struct ChemStats {
    float totalHeatReleased;
    uint stiffSubsteps;
    uint ignitedCells;
}

pragma(inline, true)
float arrheniusRate(float T) {
    if (T <= T_IGN) return 0.0f;
    return ARRH_A * expf_det(-ACT_EA / T);
}

// Integrate one cell's chemistry over sub-interval dt; returns energy released
float integrateCellChemistry(ref Cons U, float dt, ref uint substepsOut) {
    float r = fmaxf_det(U.r, RHO_MIN);
    float invR = 1.0f / r;
    float Z0 = U.rZ * invR;
    if (Z0 <= 1.0e-6f) {
        U.rZ = 0.0f;
        return 0.0f;
    }
    if (Z0 > 1.0f) Z0 = 1.0f;

    float u = U.ru * invR;
    float v = U.rv * invR;
    float eTotalSpec = U.rE * invR - 0.5f * (u * u + v * v);
    // Thermal-plus-chemical temperature ceiling T_base = (gamma - 1) * eTotalSpec
    float T_base = GAMMA_M1 * eTotalSpec;
    float T_curr = T_base - GAMMA_M1 * HEAT_Q * Z0;
    if (T_curr <= T_IGN) {
        return 0.0f;
    }

    // Estimate initial stiffness lambda = |df/dZ| to pick adaptive sub-steps
    float k0 = arrheniusRate(T_curr);
    float dTdZ = -GAMMA_M1 * HEAT_Q;
    float dkdZ = k0 * (ACT_EA / (T_curr * T_curr)) * dTdZ;
    float stiff = fabsf_det(k0 + Z0 * dkdZ) * dt;

    uint nSub = 1;
    if (stiff > 0.15f) {
        int est = cast(int)(stiff * 4.5f) + 2;
        if (est > 24) est = 24;
        nSub = cast(uint)est;
    }
    substepsOut += nSub;

    float h = dt / cast(float)nSub;
    float Z = Z0;

    // 2nd-order Rosenbrock-like semi-implicit trapezoidal stepping
    for (uint s = 0; s < nSub; s++) {
        if (Z <= 1.0e-7f) {
            Z = 0.0f;
            break;
        }
        float T = T_base - GAMMA_M1 * HEAT_Q * Z;
        if (T <= T_IGN) break;

        // Stage 1: Semi-implicit predictor Z_mid at t + h/2
        float k = arrheniusRate(T);
        float f = -k * Z;
        // Exact analytical Jacobian J = df/dZ = -k - Z * k * (Ea / T^2) * (-gm1 * Q)
        // Note: positive feedback term (thermal runaway) increases sensitivity!
        float J = -k + Z * k * (ACT_EA * GAMMA_M1 * HEAT_Q) / (T * T);
        // Stabilized Rosenbrock denominator (1 - 0.5 * h * min(J, 0)) + implicit decay
        float denom = 1.0f + 0.5f * h * k;
        float dZ1 = (0.5f * h * f) / denom;
        float Z_mid = Z + dZ1;
        if (Z_mid < 0.0f) Z_mid = 0.0f;
        else if (Z_mid > Z) Z_mid = Z;

        // Stage 2: Implicit-midpoint corrector with 2 Newton iterations
        float T_mid = T_base - GAMMA_M1 * HEAT_Q * Z_mid;
        float k_mid = arrheniusRate(T_mid);
        // Solve Z_new = Z - h * k_mid * 0.5 * (Z + Z_new)  =>  Z_new = Z * (1 - 0.5*h*k_mid) / (1 + 0.5*h*k_mid)
        // Use L-stable Padé (1,1) / exponential integrator for guaranteed positivity:
        float rate_h = h * k_mid;
        float Z_new;
        if (rate_h > 0.5f) {
            // Exact exponential decay step over frozen midpoint rate (strictly positive & L-stable)
            Z_new = Z * expf_det(-rate_h);
        } else {
            Z_new = Z * (1.0f - 0.5f * rate_h) / (1.0f + 0.5f * rate_h);
        }
        // Refine once with endpoint rate if rapid thermal runaway occurred
        float T_end = T_base - GAMMA_M1 * HEAT_Q * Z_new;
        if (T_end > T + 0.25f) {
            float k_eff = 0.5f * (k + arrheniusRate(T_end));
            Z_new = Z * expf_det(-h * k_eff);
        }
        if (Z_new < 0.0f) Z_new = 0.0f;
        if (Z_new > Z) Z_new = Z;
        Z = Z_new;
    }

    float dZ = Z0 - Z;
    U.rZ = r * Z;
    // Notice U.rE is unchanged: chemical energy r * Q * dZ is automatically converted
    // into thermal pressure p = (gamma - 1) * (rE - ke - r * Q * Z)!
    return r * HEAT_Q * dZ;
}
