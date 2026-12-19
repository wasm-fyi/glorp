#ifndef CARR_MADAN_H
#define CARR_MADAN_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MAX_STRIKES 256

typedef struct {
    double strike;
    double vol;
    double call_px;
    double put_px;
    double otm_q;
    double weight;
} StrikeQuote;

typedef struct {
    double spot;
    double rate;
    double div_yield;
    double tte_years;
    double atm_vol;
    double skew;
    double convexity;
    double wing;
    int32_t num_strikes;
    StrikeQuote quotes[MAX_STRIKES];
} ExpirySurface;

typedef struct {
    double forward;
    double k0;
    double fair_var;
    double fair_vol;
    double replication_err_bps;
    int32_t active_otm_count;
} VarianceSwapResult;

typedef struct {
    double vix_30d;
    double near_vol;
    double next_vol;
    double fwd_var_30_60;
} VixInterpResult;

double bs_norm_cdf(double x);
void build_option_strip(ExpirySurface *surf, double min_m, double max_m);
VarianceSwapResult price_carr_madan_var_swap(const ExpirySurface *surf);
VixInterpResult compute_vix_30d(const ExpirySurface *near_surf, const ExpirySurface *next_surf);
double evaluate_log_contract_hedge(const ExpirySurface *surf, const VarianceSwapResult *vs, double s_terminal);

#ifdef __cplusplus
}
#endif

#endif
