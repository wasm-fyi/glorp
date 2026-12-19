#include "bdt.hpp"
#include "math.h"

OasResult solve_bond_oas(const BdtLattice &lat, const CallableBond &bond) {
    /* Bracketed secant + bisection for OAS in [-0.02, +0.12] */
    double lo = -0.020;
    double hi =  0.120;
    double f_lo = lat.price_bond(bond, lo) - bond.market_price;
    double f_hi = lat.price_bond(bond, hi) - bond.market_price;

    double oas = 0.015;
    if (f_lo * f_hi <= 0.0) {
        for (int iter = 0; iter < 28; iter++) {
            double mid = 0.5 * (lo + hi);
            double f_mid = lat.price_bond(bond, mid) - bond.market_price;
            oas = mid;
            if (fabs(f_mid) < 1e-7) break;
            if (f_lo * f_mid <= 0.0) {
                hi = mid;
                f_hi = f_mid;
            } else {
                lo = mid;
                f_lo = f_mid;
            }
        }
    }

    /* Compute OAS effective duration and convexity via +/- 10bp lattice shifts */
    BdtLattice lat_up = lat;
    BdtLattice lat_dn = lat;
    const double shift = 0.0010; /* 10 bps */
    for (int i = 0; i <= lat.n_steps; i++) {
        lat_up.zero_rates[i] += shift;
        lat_dn.zero_rates[i] -= shift;
    }
    lat_up.calibrate();
    lat_dn.calibrate();

    double p0 = lat.price_bond(bond, oas);
    double p_up = lat_up.price_bond(bond, oas);
    double p_dn = lat_dn.price_bond(bond, oas);

    OasResult res;
    res.oas_bps = oas * 10000.0;
    res.model_price = p0;
    res.oas_duration = (p_dn - p_up) / (2.0 * p0 * shift);
    res.oas_convexity = (p_dn + p_up - 2.0 * p0) / (p0 * shift * shift);
    return res;
}
