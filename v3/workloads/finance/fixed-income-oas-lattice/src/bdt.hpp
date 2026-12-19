#ifndef BDT_HPP
#define BDT_HPP

#include <stdint.h>
#include <stddef.h>

static constexpr int MAX_STEPS = 48;
static constexpr int MAX_CALL_SCHED = 12;

struct CallScheduleEntry {
    int step;
    double call_price; /* per 100 par */
};

struct PutScheduleEntry {
    int step;
    double put_price; /* per 100 par */
};

struct CallableBond {
    double par;
    double coupon_rate; /* annual */
    int freq;           /* coupons per year, e.g. 2 or 4 */
    int maturity_steps; /* in lattice steps (dt = 0.25y) */
    double market_price;
    int n_calls;
    CallScheduleEntry calls[MAX_CALL_SCHED];
    int n_puts;
    PutScheduleEntry puts[4];
};

struct BdtLattice {
    int n_steps;
    double dt;
    double zero_rates[MAX_STEPS + 1];
    double disc_factors[MAX_STEPS + 1];
    double sigma[MAX_STEPS];
    double u_median[MAX_STEPS]; /* calibrated median short rate at step i */

    double rate_at(int i, int j) const;
    void calibrate();
    double price_bond(const CallableBond &bond, double oas_spread) const;
};

struct OasResult {
    double oas_bps;
    double model_price;
    double oas_duration;
    double oas_convexity;
};

OasResult solve_bond_oas(const BdtLattice &lat, const CallableBond &bond);
int32_t sat_i32(double x);

#endif
