#pragma once

#include "psa_model.hpp"

namespace glorp::mbs {

struct YieldCurve {
    double r_short;   // Short end (annual continuous/monthly rate)
    double r_long;    // Long end asymptote
    double slope_tau; // Nelson-Siegel decay speed
    double sigma;     // Annual short-rate volatility (e.g. 0.012)
    double mean_rev;  // Hull-White / BDT mean reversion speed
};

struct OASResult {
    double oas_bps;
    double model_price;
    double eff_duration;
    double eff_convexity;
    double wal_years;
    int iterations;
};

struct LatticeModel {
    int steps;
    double dt;
    // Calibrated monthly short rates r[t][j] stored flat with stride (steps + 1)
    // Using a quarterly-stepped or 60-step (semi-annual/monthly hybrid) or 120-step lattice
    // Here we build a 120-step (quarterly = 30 yrs * 4) calibrated BDT-style rate tree
    static constexpr int LATTICE_STEPS = 120;
    double short_rate[LATTICE_STEPS + 1][LATTICE_STEPS + 1];
    double par_10y_rate[LATTICE_STEPS + 1][LATTICE_STEPS + 1];
    double df_mkt[LATTICE_STEPS + 1];
};

void build_calibrated_lattice(const YieldCurve &curve, double shift_bps, LatticeModel &lat);

double price_mbs_lattice(const PoolSpec &spec, const LatticeModel &lat, double oas_bps,
                         double *out_wal = nullptr);

OASResult solve_oas_and_risk(const PoolSpec &spec, const YieldCurve &curve, double market_price);

} // namespace glorp::mbs
