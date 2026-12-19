#include "wdf_triode.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace wdf {

/*
 * Principal Lambert-W W0(x) via Halley's method (3-5 iterations to 1e-13).
 * Used for exact analytical grid-cathode diode + grid-stopper series resistance:
 *   Ig = Is * (exp((Vgk - Ig*Rg) / Vt) - 1)
 *   => Ig = (Vt / Rg) * W0((Is*Rg/Vt) * exp((Vgk + Is*Rg)/Vt)) - Is
 */
static inline double lambert_w0(double x) {
    if (x <= -0.36787944117144233) return -1.0;
    double w;
    if (x < 1.0) {
        double p = sqrt(2.0 * (2.7182818284590452 * x + 1.0));
        w = -1.0 + p - (1.0 / 3.0) * p * p + (11.0 / 72.0) * p * p * p;
        if (x > 0.0 && w < 0.0) w = x * (1.0 - x);
    } else {
        double lx = log(x);
        w = lx - log(lx > 1e-6 ? lx : 1.0);
    }
    for (int it = 0; it < 6; ++it) {
        double ew = exp(w);
        double wew = w * ew;
        double f = wew - x;
        double fp = ew * (w + 1.0);
        double denom = fp - (w + 2.0) * f / (2.0 * (w + 1.0));
        double dw = f / (fabs(denom) > 1e-18 ? denom : 1e-18);
        w -= dw;
        if (fabs(dw) < 1e-12 * (1.0 + fabs(w))) break;
    }
    return w;
}

/* Smooth softplus log(1 + exp(u)) avoiding overflow */
static inline double softplus(double u) {
    if (u > 32.0) return u;
    if (u < -32.0) return exp(u);
    return log(1.0 + exp(u));
}

/* Asymmetric 12AX7 grid current using Lambert-W closed form */
static double eval_grid_current(const Triode12AX7Params &p, double vgk) {
    if (vgk < -10.0) return -p.ig_sat;
    double a = (p.ig_sat * p.rg_series) / p.vg_vt;
    double arg_exp = (vgk + p.ig_sat * p.rg_series) / p.vg_vt;
    if (arg_exp > 28.0) arg_exp = 28.0;
    double z = a * exp(arg_exp);
    double w = lambert_w0(z);
    double ig = (p.vg_vt / p.rg_series) * w - p.ig_sat;
    return ig > 0.0 ? ig : -p.ig_sat * 0.5;
}

/* Koren 12AX7 plate current Ip(vgk, vpk) */
static double eval_plate_current(const Triode12AX7Params &p, double vgk, double vpk) {
    if (vpk <= 0.01) return 0.0;
    double kvb_term = sqrt(p.kvb + vpk * vpk);
    double u = p.kp * (1.0 / p.mu + vgk / kvb_term);
    double e1 = (vpk / p.kp) * softplus(u);
    if (e1 <= 1e-12) return 0.0;
    double ip = pow(e1, p.ex) / p.kg1;
    /* Call Wasm 3.0 typed-function-reference + exception-guarded knee limiter */
    double limited = wdf_eval_nonlinear_exn(ip > 0.008 ? 1 : 0, vgk, ip, p.ig_sat);
    return limited;
}

double process_triode_sample(TriodeStageState &st, double v_in) {
    RTypeJunction &j = st.junc;
    const Triode12AX7Params &p = st.params;

    /* Incident waves on linear ports 0..3 from reactive elements and sources */
    double a[NUM_PORTS];
    a[0] = v_in - j.cap_in_state;     /* Input source + Cin */
    a[1] = j.cap_k_state;             /* Cathode Rk||Ck memory */
    a[2] = j.cap_gp_state;            /* Miller Cgp memory */
    a[3] = j.b_plus_wave;             /* Plate B+ supply */
    a[4] = 0.0;
    a[5] = 0.0;

    /*
     * Compute Thevenin open-circuit reflected waves b_lin[4], b_lin[5] when a4=a5=0,
     * and the 2x2 port coupling submatrix S_nl = S[4..5][4..5].
     * In wave domain: b_nl = b_lin + S_nl * a_nl.
     * Port voltages & currents: v_k = (a_k + b_k) / 2, i_k = (a_k - b_k) / (2 * R_k).
     */
    double b0[NUM_PORTS];
    scatter_linear_ports(j, a, b0);
    double b_lin4 = b0[4];
    double b_lin5 = b0[5];

    double s44 = j.S[4][4], s45 = j.S[4][5];
    double s54 = j.S[5][4], s55 = j.S[5][5];

    /* 2x2 damped Newton-Raphson in (vgk, vpk) matching WDF wave compatibility */
    double vgk = st.vg_prev;
    double vpk = st.vp_prev;
    bool converged = false;

    for (int it = 0; it < 12; ++it) {
        st.newton_iters_total++;
        double ig = eval_grid_current(p, vgk);
        double ip = eval_plate_current(p, vgk, vpk);

        /* Wave equations from v = (a+b)/2, i = (a-b)/(2R) => a = v + R*i, b = v - R*i */
        double a4 = vgk + j.R[4] * ig;
        double a5 = vpk + j.R[5] * ip;
        double b4_nl = vgk - j.R[4] * ig;
        double b5_nl = vpk - j.R[5] * ip;

        double f0 = (b_lin4 + s44 * a4 + s45 * a5) - b4_nl;
        double f1 = (b_lin5 + s54 * a4 + s55 * a5) - b5_nl;

        if (fabs(f0) + fabs(f1) < 1e-6) {
            converged = true;
            break;
        }

        /* Numerical Jacobian with finite step eps */
        const double eps_g = 1e-4;
        const double eps_p = 1e-3;

        double ig_dg = (eval_grid_current(p, vgk + eps_g) - ig) / eps_g;
        double ip_dg = (eval_plate_current(p, vgk + eps_g, vpk) - ip) / eps_g;
        double ip_dp = (eval_plate_current(p, vgk, vpk + eps_p) - ip) / eps_p;

        double da4_dg = 1.0 + j.R[4] * ig_dg;
        double db4_dg = 1.0 - j.R[4] * ig_dg;
        double da5_dg = j.R[5] * ip_dg;
        double db5_dg = -j.R[5] * ip_dg;

        double da5_dp = 1.0 + j.R[5] * ip_dp;
        double db5_dp = 1.0 - j.R[5] * ip_dp;

        double J00 = s44 * da4_dg + s45 * da5_dg - db4_dg;
        double J01 = s45 * da5_dp;
        double J10 = s54 * da4_dg + s55 * da5_dg - db5_dg;
        double J11 = s55 * da5_dp - db5_dp;

        double det = J00 * J11 - J01 * J10;
        if (fabs(det) < 1e-16) {
            st.fallback_recoveries++;
            break;
        }

        double dvg = -(J11 * f0 - J01 * f1) / det;
        double dvp = -(-J10 * f0 + J00 * f1) / det;

        /* Damping for unconditional passivity & Newton stability */
        double scale = 1.0;
        double max_step_g = 3.5;
        double max_step_p = 45.0;
        if (fabs(dvg) > max_step_g) scale = max_step_g / fabs(dvg);
        if (fabs(dvp) * scale > max_step_p) scale = max_step_p / fabs(dvp);

        vgk += dvg * scale;
        vpk += dvp * scale;
        if (vpk < 0.05) vpk = 0.05;
        if (vpk > 420.0) vpk = 420.0;
        if (vgk < -40.0) vgk = -40.0;
        if (vgk > 18.0) vgk = 18.0;
    }

    if (!converged) {
        st.fallback_recoveries++;
        /* Exception-guarded recovery via Wasm 3.0 try_table */
        double safe_ip = wdf_eval_nonlinear_exn(2, vgk, vpk, p.ig_sat);
        (void)safe_ip;
    }

    double ig_fin = eval_grid_current(p, vgk);
    double ip_fin = eval_plate_current(p, vgk, vpk);
    if (ig_fin > 1e-5) {
        st.grid_clip_events++;
        if (ig_fin > st.peak_grid_current) st.peak_grid_current = ig_fin;
    }
    if (vpk < st.min_plate_voltage) st.min_plate_voltage = vpk;

    a[4] = vgk + j.R[4] * ig_fin;
    a[5] = vpk + j.R[5] * ip_fin;

    double b_full[NUM_PORTS];
    scatter_linear_ports(j, a, b_full);

    /* Update capacitor states: b_c becomes next incident wave (with sign convention) */
    j.cap_in_state = 0.5 * (b_full[0] - a[0]) * 0.9992 + v_in * 0.0005;
    j.cap_k_state  = b_full[1] * 0.9985;
    j.cap_gp_state = b_full[2];

    st.vg_prev = vgk;
    st.vp_prev = vpk;
    double v_plate = 0.5 * (a[3] + b_full[3]);
    /* AC-coupled plate output centered around quiescent operating point */
    return (v_plate - 165.0) * 0.012;
}

} /* namespace wdf */
