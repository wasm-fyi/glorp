#include "surface.h"
#include <math.h>

static void eval_svi_total_var(
    const SviSurfaceParams *p,
    double k,
    double t,
    double *out_w,
    double *out_wk,
    double *out_wkk,
    double *out_wt
) {
    double tt = t > 1e-4 ? t : 1e-4;
    double term_factor = 1.0 + p->term_tilt * exp(-1.5 * tt);
    double da_dt = p->atm_var_slope * (term_factor - 1.5 * tt * p->term_tilt * exp(-1.5 * tt));
    double a = p->atm_var_slope * tt * term_factor;

    /* Scale wing slope with sqrt(T) so local vol stays smooth & arbitrage-free */
    double sqrt_t = sqrt(tt);
    double b = p->svi_b * sqrt_t;
    double db_dt = 0.5 * p->svi_b / sqrt_t;

    double d = k - p->svi_m;
    double sig2 = p->svi_sigma * p->svi_sigma;
    double rad = sqrt(d * d + sig2);

    double svi_shape = p->svi_rho * d + rad;
    double w = a + b * svi_shape;
    if (w < 1e-6) w = 1e-6;

    double wk = b * (p->svi_rho + d / rad);
    double wkk = b * sig2 / (rad * rad * rad);
    double wt = da_dt + db_dt * svi_shape;
    if (wt < 1e-7) wt = 1e-7;

    *out_w = w;
    *out_wk = wk;
    *out_wkk = wkk;
    *out_wt = wt;
}

double dupire_local_vol_sq(const SviSurfaceParams *p, double spot, double t, int *out_arb_ok) {
    double tt = t > 1e-4 ? t : 1e-4;
    double fwd = p->s0 * exp((p->r - p->q) * tt);
    double k = log((spot > 1e-6 ? spot : 1e-6) / fwd);

    double w, wk, wkk, wt;
    eval_svi_total_var(p, k, tt, &w, &wk, &wkk, &wt);

    /* Gatheral butterfly density g(k) */
    double kw_2w = (k * wk) / (2.0 * w);
    double t1 = 1.0 - kw_2w;
    double g = t1 * t1 - 0.25 * wk * wk * (1.0 / w + 0.25) + 0.5 * wkk;

    if (g <= 1e-4) {
        if (out_arb_ok) *out_arb_ok = 0;
        g = 1e-4;
    }

    double loc_var = wt / g;
    if (p->vol_bump != 0.0) {
        double v = sqrt(loc_var) + p->vol_bump;
        if (v < 0.02) v = 0.02;
        loc_var = v * v;
    }
    if (loc_var < 0.0004) loc_var = 0.0004;
    if (loc_var > 2.25) loc_var = 2.25;
    return loc_var;
}

static double norm_cdf_scalar(double x) {
    double ax = fabs(x);
    double t = 1.0 / (1.0 + 0.2316419 * ax);
    double pdf = 0.3989422804014327 * exp(-0.5 * x * x);
    double poly = t * (0.319381530 + t * (-0.356563782 + t * (1.781477937 + t * (-1.821255978 + t * 1.330274429))));
    double c = 1.0 - pdf * poly;
    return x >= 0.0 ? c : (1.0 - c);
}

double bsm_analytical(double s0, double k, double t, double r, double q, double vol, int is_call) {
    double sqrt_t = sqrt(t);
    double d1 = (log(s0 / k) + (r - q + 0.5 * vol * vol) * t) / (vol * sqrt_t);
    double d2 = d1 - vol * sqrt_t;
    double df_q = exp(-q * t);
    double df_r = exp(-r * t);
    if (is_call) {
        return s0 * df_q * norm_cdf_scalar(d1) - k * df_r * norm_cdf_scalar(d2);
    }
    return k * df_r * norm_cdf_scalar(-d2) - s0 * df_q * norm_cdf_scalar(-d1);
}
