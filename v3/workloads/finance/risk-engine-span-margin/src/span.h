#ifndef GLORP_SPAN_H
#define GLORP_SPAN_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

#define SPAN_NUM_SCENARIOS 16
#define SPAN_NUM_COMMODITIES 12
#define SPAN_NUM_MONTH_BUCKETS 6
#define SPAN_MAX_POSITIONS 192
#define SPAN_NUM_INTER_PAIRS 8

typedef enum {
    INSTR_FUTURE = 0,
    INSTR_CALL   = 1,
    INSTR_PUT    = 2
} InstrKind;

typedef struct {
    int32_t comm_id;            /* 0 .. 11 */
    float   underlying_px;      /* current futures price */
    float   contract_mult;      /* dollar multiplier per point */
    float   price_scan_range;   /* 100% price scan range in points */
    float   vol_scan_shift;     /* absolute implied vol shift (e.g. 0.04) */
    float   base_vol;           /* baseline ATM implied vol */
    float   intra_spread_rate;  /* $/delta calendar spread charge */
    float   som_rate;           /* short option minimum $/contract */
    float   spot_month_charge;  /* front-month delivery risk $/contract */
    float   risk_free_rate;
} CommoditySpec;

typedef struct {
    int32_t comm_id;
    int32_t month_bucket;       /* 0 .. 5 (0 = front/spot month) */
    InstrKind kind;
    float   qty;                /* signed contracts (+long, -short) */
    float   strike;             /* option strike (0 for future) */
    float   ttm_years;          /* time to maturity in years */
    float   vol_skew;           /* smile/skew offset */
} SpanPosition;

typedef struct {
    int32_t comm_a;
    int32_t comm_b;
    float   ratio_a;            /* delta weight ratio A:B */
    float   ratio_b;
    float   credit_rate;        /* fraction of scan risk credited (e.g. 0.70) */
} InterSpreadRule;

typedef struct {
    float _Alignas(16) scen_pnl[SPAN_NUM_SCENARIOS]; /* loss is negative */
    float base_value;
    float delta;
} PositionRiskArray;

typedef struct {
    float scan_risk[SPAN_NUM_COMMODITIES];
    float intra_spread[SPAN_NUM_COMMODITIES];
    float spot_charge[SPAN_NUM_COMMODITIES];
    float som_floor[SPAN_NUM_COMMODITIES];
    float inter_credit[SPAN_NUM_COMMODITIES];
    float net_option_value[SPAN_NUM_COMMODITIES];
    float total_initial_margin;
    float total_maintenance_margin;
    float total_inter_credit;
} SpanMarginReport;

void span_init_commodities(CommoditySpec out[SPAN_NUM_COMMODITIES]);
void span_init_inter_rules(InterSpreadRule out[SPAN_NUM_INTER_PAIRS]);
int32_t span_generate_portfolio(
    uint64_t seed,
    int32_t mode,
    const CommoditySpec comms[SPAN_NUM_COMMODITIES],
    SpanPosition *out_pos,
    int32_t max_pos
);

/* Vectorized 16-scenario Black-76 option & futures risk array pricer (relaxed-SIMD) */
void span_price_position_16(
    const SpanPosition *pos,
    const CommoditySpec *comm,
    PositionRiskArray *out_arr
);

/* Full CME SPAN margin aggregation across commodities, intra-spreads & inter-credits */
void span_evaluate_portfolio(
    const CommoditySpec comms[SPAN_NUM_COMMODITIES],
    const InterSpreadRule rules[SPAN_NUM_INTER_PAIRS],
    const SpanPosition *positions,
    int32_t n_pos,
    SpanMarginReport *out_report
);

#endif
