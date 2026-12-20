#pragma once

#include <stdint.h>

namespace glorp::mbs {

constexpr int MAX_MONTHS = 360;

struct PoolSpec {
    double orig_balance;     // Initial pool face value (e.g. 100.0)
    double wac;              // Weighted average coupon (annual decimal, e.g. 0.060)
    double pass_through;     // Investor pass-through rate (annual decimal, e.g. 0.055)
    int wam;                 // Weighted average maturity in months (<= 360)
    int wala;                // Weighted average loan age in months
    double psa_speed;        // Base PSA speed (100.0 = 100 PSA)
    double refi_sensitivity; // Refinancing S-curve multiplier (0.0 for pure PSA)
    double burnout_alpha;    // Pool burnout exponent on remaining factor
};

struct CashflowSchedule {
    int num_months;
    double interest[MAX_MONTHS];
    double sched_principal[MAX_MONTHS];
    double prepay_principal[MAX_MONTHS];
    double total_cf[MAX_MONTHS];
    double end_balance[MAX_MONTHS];
    double wal_years;
    double total_principal;
    double total_interest;
};

double psa_cpr(int loan_age_month, double psa_speed);
double refi_cpr(int loan_age_month, double wac, double market_mtg_rate,
                double pool_factor, const PoolSpec &spec);
double cpr_to_smm(double cpr);

void project_cashflows(const PoolSpec &spec, double market_mtg_rate, CashflowSchedule &out);

// SIMD128-accelerated present value & Macaulay duration over 360-month cashflows
double discount_schedule_simd(const CashflowSchedule &sched, const double *spot_rates, double oas_bps);

} // namespace glorp::mbs
