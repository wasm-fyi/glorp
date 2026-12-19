#ifndef CAT_MODEL_H
#define CAT_MODEL_H

#include <stdint.h>
#include <stddef.h>

#define NUM_ELT_EVENTS 320
#define NUM_LAYERS     6
#define NUM_SIM_YEARS  50000

typedef struct {
    uint32_t event_id;
    uint32_t peril_id;      /* 0 = US_WIND, 1 = JP_QUAKE, 2 = EU_STORM */
    float rate;             /* annual Poisson frequency */
    float mean_loss;        /* expected loss ($M) */
    float std_dev;          /* secondary uncertainty std ($M) */
    float exp_value;        /* exposure cap ($M) */
    float prob_cdf_end;     /* cumulative normalized frequency for sampling */
    float pad;
} CatEvent;

typedef struct {
    uint32_t layer_id;
    uint32_t peril_mask;    /* bitmask of covered perils */
    float occ_attach;       /* occurrence attachment ($M) */
    float occ_limit;        /* occurrence limit ($M) */
    float agg_deductible;   /* annual aggregate deductible ($M) */
    float agg_limit;        /* annual aggregate limit ($M) */
    float ceded_share;      /* placement % (0..1) */
    float reinstatement_rate; /* e.g., 1.0 for 100% pro-rata */
    float max_reinstatements;
    float base_premium;     /* initial layer premium ($M) */
} TreatyLayer;

typedef struct {
    CatEvent events[NUM_ELT_EVENTS];
    TreatyLayer layers[NUM_LAYERS];
    int num_layers;
    float total_lambda;
} CatProgram;

typedef struct {
    double gross_oep_aal;
    double gross_aep_aal;
    double net_oep_aal;
    double net_aep_aal;
    double total_ceded_loss;
    double total_reinst_prem;
    double oep_100yr;
    double oep_250yr;
    double aep_100yr;
    double aep_250yr;
    double tvar_250yr_aep;
    uint64_t total_events_drawn;
} CatSimSummary;

int build_cat_program(CatProgram *prog);
void run_cat_simulation(const CatProgram *prog, CatSimSummary *out, uint64_t *curve_hash_out);

#endif
