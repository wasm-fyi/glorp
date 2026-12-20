module atmos;

import math_d;

extern(C) @nogc nothrow:

enum int NZ = 80;
enum double DZ = 150.0;       /* 150 m vertical spacing -> 12 km column */
enum double G_ACC = 9.80665;
enum double RD = 287.058;     /* Dry air gas constant J/(kg K) */
enum double RV = 461.5;       /* Water vapor gas constant J/(kg K) */
enum double EPS_V = RD / RV;  /* ~0.622 */
enum double CP_AIR = 1004.0;
enum double LV_VAP = 2.501e6; /* Latent heat of vaporization J/kg */
enum double P0_SFC = 100000.0;

struct AtmosColumn {
    double[NZ] z;
    double[NZ] p;
    double[NZ] rho;
    double[NZ] exner;
    double[NZ] t_base;
    double[NZ] theta;
    double[NZ] qv;
    double[NZ] qc;
    double[NZ] qr;
    double[NZ] w;
    double precip_mass; /* accumulated surface rain mass kg/m^2 */
}

double sat_vapor_pressure(double temp_k) {
    double tc = temp_k - 273.15;
    if (tc < -80.0) tc = -80.0;
    if (tc > 60.0) tc = 60.0;
    return 610.94 * exp_d((17.625 * tc) / (tc + 243.04));
}

double sat_mixing_ratio(double temp_k, double press_pa) {
    double es = sat_vapor_pressure(temp_k);
    double denom = press_pa - es;
    if (denom < 100.0) denom = 100.0;
    return EPS_V * es / denom;
}

void init_hydrostatic_column(AtmosColumn* col, double t_sfc, double rh_sfc, double w_max, int profile_kind) {
    col.precip_mass = 0.0;
    double p_cur = P0_SFC;
    double t_prev = t_sfc;

    for (int k = 0; k < NZ; k++) {
        double zk = (cast(double)k + 0.5) * DZ;
        col.z[k] = zk;

        /* Piecewise tropospheric + tropopause lapse rate */
        double lapse = (zk < 10500.0) ? 0.0068 : 0.0010;
        double tk = t_sfc - lapse * (zk < 10500.0 ? zk : 10500.0)
                          - 0.0010 * (zk > 10500.0 ? (zk - 10500.0) : 0.0);
        if (tk < 195.0) tk = 195.0;

        if (k > 0) {
            double t_mean = 0.5 * (t_prev + tk);
            p_cur *= exp_d(-G_ACC * DZ / (RD * t_mean));
        }
        t_prev = tk;

        col.p[k] = p_cur;
        col.rho[k] = p_cur / (RD * tk);
        col.exner[k] = pow_d(p_cur / P0_SFC, RD / CP_AIR);
        col.t_base[k] = tk;
        col.theta[k] = tk / col.exner[k];

        double qvs = sat_mixing_ratio(tk, p_cur);
        double rh = rh_sfc;
        if (profile_kind == 0) {
            /* Moist boundary layer + mid-level cloud deck */
            rh = rh_sfc * exp_d(-zk / 5500.0);
            if (zk > 1200.0 && zk < 4200.0) rh = max_d(rh, 0.96);
        } else if (profile_kind == 1) {
            /* Deep tropical moist column */
            rh = rh_sfc * exp_d(-zk / 7500.0);
            if (zk > 900.0 && zk < 6500.0) rh = max_d(rh, 0.99);
        } else if (profile_kind == 2) {
            /* Continental severe storm column */
            rh = rh_sfc * exp_d(-zk / 6000.0);
            if (zk > 1500.0 && zk < 5500.0) rh = max_d(rh, 0.97);
        } else {
            /* Dry sub-cloud virga layer + elevated cloud */
            rh = (zk < 2500.0) ? (0.35 + 0.10 * (zk / 2500.0)) : 0.95 * exp_d(-(zk - 2500.0) / 5000.0);
        }

        col.qv[k] = qvs * min_d(rh, 1.02);
        col.qc[k] = (profile_kind == 3 && zk > 2800.0 && zk < 5200.0) ? 0.0018 : 0.0;
        col.qr[k] = (profile_kind == 3 && zk > 2600.0 && zk < 4500.0) ? 0.0008 : 0.0;

        /* Sinusoidal convective updraft profile vanishing at ground & top */
        double s = zk / (cast(double)NZ * DZ);
        double bell = 4.0 * s * (1.0 - s);
        if (profile_kind == 3) bell *= 0.25;
        col.w[k] = w_max * bell * bell;
    }
}

void saturation_adjustment(AtmosColumn* col) {
    enum double L_CP = LV_VAP / CP_AIR;
    for (int k = 0; k < NZ; k++) {
        double p = col.p[k];
        double pi = col.exner[k];
        double t = col.theta[k] * pi;
        double qv = col.qv[k];
        double qc = col.qc[k];

        /* 3 Newton-Raphson iterations using Clausius-Clapeyron slope */
        for (int it = 0; it < 3; it++) {
            double qvs = sat_mixing_ratio(t, p);
            double dqvs_dt = (EPS_V * LV_VAP * qvs) / (RD * t * t);
            double f = qv - qvs;
            double delta = f / (1.0 + L_CP * dqvs_dt);
            /* Clamp condensation/evaporation to available cloud water */
            if (delta < -qc) delta = -qc;
            if (delta > qv) delta = qv;
            if (abs_d(delta) < 1e-12) break;
            qv -= delta;
            qc += delta;
            t += L_CP * delta;
        }
        if (qc < 0.0) qc = 0.0;
        if (qv < 0.0) qv = 0.0;
        col.qv[k] = qv;
        col.qc[k] = qc;
        col.theta[k] = t / pi;
    }
}
