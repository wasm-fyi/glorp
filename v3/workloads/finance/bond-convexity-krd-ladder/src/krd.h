#ifndef KRD_H
#define KRD_H

#include <stdint.h>
#include <stddef.h>

#define NUM_TENORS 11
#define MAX_BONDS  64
#define MAX_HEDGES 11

typedef struct {
    double pv;
    double dv01;
} PvDv01;

typedef struct {
    double notional;
    double coupon;      /* annual coupon rate, e.g. 0.045 */
    double maturity;    /* years, 0.25 .. 30.0 */
    double spread;      /* OAS / credit spread in decimal */
    int32_t freq;       /* 2 = semiannual, 4 = quarterly */
    int32_t callable;   /* 1 if step-up callable / amortized weighting */
} Bond;

typedef struct {
    double unit_pv;
    double krd[NUM_TENORS];
    double cost_bps;
    double max_notional;
} HedgeInst;

typedef struct {
    double tenors[NUM_TENORS];
    double base_rates[NUM_TENORS];
} YieldCurve;

double krd_tent_weight(const YieldCurve *curve, int tenor_idx, double t);
double curve_zero_rate(const YieldCurve *curve, double t, int bump_idx, double bump_bp);

/* Returns {pv, dv01} by value to exercise Wasm multivalue ABI */
PvDv01 price_bond_simd(const Bond *b, const YieldCurve *curve, int bump_idx, double bump_bp);

void compute_portfolio_krd(
    const Bond *bonds,
    int n_bonds,
    const YieldCurve *curve,
    double out_krd[NUM_TENORS],
    double out_krc[NUM_TENORS],
    double *out_total_pv,
    double *out_eff_dur,
    double *out_eff_conv
);

int solve_hedge_simplex(
    const double target_dv01[NUM_TENORS],
    const HedgeInst hedges[MAX_HEDGES],
    double out_notionals[MAX_HEDGES],
    double out_residual[NUM_TENORS]
);

int32_t sat_quantize_i32(double x);

#endif
