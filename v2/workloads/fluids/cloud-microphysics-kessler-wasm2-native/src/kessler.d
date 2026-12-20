module kessler;

import math_d;
import atmos;

extern(C) @nogc nothrow:

struct KesslerDiagnostics {
    double initial_water;
    double final_water;
    double mass_rel_err;
    double peak_qc;
    double peak_qr;
    double precip_mm;
    double max_vt;
}

private void advect_upwind_scalar(double* field, const double* rho, const double* w, double dt) {
    double[NZ] next;
    for (int k = 0; k < NZ; k++) {
        double flux_bot = 0.0;
        double flux_top = 0.0;
        if (k > 0) {
            double w_bot = 0.5 * (w[k - 1] + w[k]);
            if (w_bot >= 0.0) {
                flux_bot = rho[k - 1] * w_bot * field[k - 1];
            } else {
                flux_bot = rho[k] * w_bot * field[k];
            }
        }
        if (k + 1 < NZ) {
            double w_top = 0.5 * (w[k] + w[k + 1]);
            if (w_top >= 0.0) {
                flux_top = rho[k] * w_top * field[k];
            } else {
                flux_top = rho[k + 1] * w_top * field[k + 1];
            }
        }
        double upd = field[k] - (dt / (rho[k] * DZ)) * (flux_top - flux_bot);
        next[k] = upd > 0.0 ? upd : 0.0;
    }
    for (int k = 0; k < NZ; k++) {
        field[k] = next[k];
    }
}

private void advect_upwind_theta(AtmosColumn* col, double dt) {
    double[NZ] next;
    for (int k = 0; k < NZ; k++) {
        if (k == 0 || k == NZ - 1) {
            next[k] = col.theta[k];
            continue;
        }
        double wk = col.w[k];
        if (wk >= 0.0) {
            double c = wk * dt / DZ;
            if (c > 0.9) c = 0.9;
            next[k] = col.theta[k] - c * (col.theta[k] - col.theta[k - 1]);
        } else {
            double c = -wk * dt / DZ;
            if (c > 0.9) c = 0.9;
            next[k] = col.theta[k] - c * (col.theta[k + 1] - col.theta[k]);
        }
    }
    for (int k = 0; k < NZ; k++) {
        col.theta[k] = next[k];
    }
}

private double terminal_velocity(double rho_a, double qr, double rho0) {
    if (qr <= 1e-12) return 0.0;
    double rqr = rho_a * qr;
    double vt = 36.34 * sqrt_d(rho0 / rho_a) * pow_d(rqr, 0.1364);
    if (vt > 12.0) vt = 12.0;
    return vt;
}

private void microphysics_and_sediment(AtmosColumn* col, double dt, double* max_vt_out) {
    enum double K1_AUTO = 1.0e-3;  /* Autoconversion rate s^-1 */
    enum double QC0_THRESH = 1.0e-3;
    enum double K2_ACCR = 2.2;     /* Accretion coefficient */
    enum double L_CP = LV_VAP / CP_AIR;
    double rho0 = col.rho[0];

    /* Autoconversion, accretion, and rain evaporation */
    for (int k = 0; k < NZ; k++) {
        double qc = col.qc[k];
        double qr = col.qr[k];
        double qv = col.qv[k];
        double t = col.theta[k] * col.exner[k];
        double qvs = sat_mixing_ratio(t, col.p[k]);

        double auto_rate = (qc > QC0_THRESH) ? K1_AUTO * (qc - QC0_THRESH) : 0.0;
        /* qr^(7/8) via 3 square roots for exact deterministic exponentiation */
        double qr_accr = 0.0;
        if (qr > 1e-12 && qc > 1e-12) {
            double q12 = sqrt_d(qr);
            double q14 = sqrt_d(q12);
            double q18 = sqrt_d(q14);
            double q78 = q12 * q14 * q18;
            qr_accr = K2_ACCR * qc * q78;
        }

        double dqc = (auto_rate + qr_accr) * dt;
        if (dqc > qc) dqc = qc;
        qc -= dqc;
        qr += dqc;

        /* Subsaturated raindrop evaporation */
        if (qv < qvs && qr > 1e-12) {
            double rho_qr = col.rho[k] * qr;
            double vent = 1.6 + 124.9 * pow_d(rho_qr, 0.2046);
            double evap = (vent * (qvs - qv) * pow_d(rho_qr, 0.525)) /
                          (col.rho[k] * (5.4e5 + 2.55e9 / (col.p[k] * qvs + 1.0)));
            double devap = evap * dt;
            double max_deficit = (qvs - qv) / (1.0 + L_CP * (EPS_V * LV_VAP * qvs) / (RD * t * t));
            if (devap > max_deficit) devap = max_deficit;
            if (devap > qr) devap = qr;
            if (devap > 0.0) {
                qr -= devap;
                qv += devap;
                t -= L_CP * devap;
            }
        }

        col.qc[k] = qc;
        col.qr[k] = qr;
        col.qv[k] = qv;
        col.theta[k] = t / col.exner[k];
    }

    /* Sub-stepped CFL-safe rain sedimentation */
    enum int SUB = 4;
    double dt_sub = dt / cast(double)SUB;
    double[NZ] vt;
    double[NZ] qr_next;

    for (int s = 0; s < SUB; s++) {
        for (int k = 0; k < NZ; k++) {
            vt[k] = terminal_velocity(col.rho[k], col.qr[k], rho0);
            if (vt[k] > *max_vt_out) *max_vt_out = vt[k];
        }
        /* Surface precipitation flux from level 0 */
        double sfc_flux = col.rho[0] * vt[0] * col.qr[0] * dt_sub;
        double max_sfc = col.rho[0] * col.qr[0] * DZ;
        if (sfc_flux > max_sfc) sfc_flux = max_sfc;
        col.precip_mass += sfc_flux;

        for (int k = 0; k < NZ; k++) {
            double out_flux = col.rho[k] * vt[k] * col.qr[k] * dt_sub;
            double avail = col.rho[k] * col.qr[k] * DZ;
            if (out_flux > avail) out_flux = avail;

            double in_flux = 0.0;
            if (k + 1 < NZ) {
                in_flux = col.rho[k + 1] * vt[k + 1] * col.qr[k + 1] * dt_sub;
                double avail_up = col.rho[k + 1] * col.qr[k + 1] * DZ;
                if (in_flux > avail_up) in_flux = avail_up;
            }
            double next_val = col.qr[k] + (in_flux - out_flux) / (col.rho[k] * DZ);
            qr_next[k] = next_val > 0.0 ? next_val : 0.0;
        }
        for (int k = 0; k < NZ; k++) {
            col.qr[k] = qr_next[k];
        }
    }
}

double compute_total_water(const AtmosColumn* col) {
    double sum = col.precip_mass;
    for (int k = 0; k < NZ; k++) {
        sum += col.rho[k] * (col.qv[k] + col.qc[k] + col.qr[k]) * DZ;
    }
    return sum;
}

KesslerDiagnostics run_kessler_column(AtmosColumn* col, int steps, double dt) {
    KesslerDiagnostics diag;
    diag.initial_water = compute_total_water(col);
    diag.peak_qc = 0.0;
    diag.peak_qr = 0.0;
    diag.max_vt = 0.0;

    for (int step = 0; step < steps; step++) {
        advect_upwind_theta(col, dt);
        advect_upwind_scalar(&col.qv[0], &col.rho[0], &col.w[0], dt);
        advect_upwind_scalar(&col.qc[0], &col.rho[0], &col.w[0], dt);
        advect_upwind_scalar(&col.qr[0], &col.rho[0], &col.w[0], dt);

        saturation_adjustment(col);
        microphysics_and_sediment(col, dt, &diag.max_vt);

        for (int k = 0; k < NZ; k++) {
            if (col.qc[k] > diag.peak_qc) diag.peak_qc = col.qc[k];
            if (col.qr[k] > diag.peak_qr) diag.peak_qr = col.qr[k];
        }
    }

    diag.final_water = compute_total_water(col);
    diag.mass_rel_err = abs_d(diag.final_water - diag.initial_water) / (diag.initial_water + 1e-12);
    diag.precip_mm = col.precip_mass; /* 1 kg/m^2 = 1 mm liquid water depth */
    return diag;
}
