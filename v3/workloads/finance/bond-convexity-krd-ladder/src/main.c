#include "glorp_shim.h"
#include "cJSON.h"
#include "xxhash.h"
#include "krd.h"
#include "stdio.h"
#include "math.h"

/* Realistic market curve + futures basket JSON parsed at runtime via cJSON */
static const char MARKET_JSON[] =
    "{"
    "\"tenors\":[0.25,0.5,1.0,2.0,3.0,5.0,7.0,10.0,15.0,20.0,30.0],"
    "\"rates\":[0.0525,0.0512,0.0485,0.0452,0.0434,0.0421,0.0426,0.0435,0.0452,0.0461,0.0448],"
    "\"hedges\":["
    "{\"unit_pv\":100.0,\"cost_bps\":0.4,\"max_notional\":8000.0,\"peak\":0},"
    "{\"unit_pv\":100.0,\"cost_bps\":0.5,\"max_notional\":8000.0,\"peak\":1},"
    "{\"unit_pv\":100.0,\"cost_bps\":0.6,\"max_notional\":8000.0,\"peak\":2},"
    "{\"unit_pv\":100.0,\"cost_bps\":0.8,\"max_notional\":8000.0,\"peak\":3},"
    "{\"unit_pv\":100.0,\"cost_bps\":0.9,\"max_notional\":8000.0,\"peak\":4},"
    "{\"unit_pv\":100.0,\"cost_bps\":1.0,\"max_notional\":8000.0,\"peak\":5},"
    "{\"unit_pv\":100.0,\"cost_bps\":1.1,\"max_notional\":8000.0,\"peak\":6},"
    "{\"unit_pv\":100.0,\"cost_bps\":1.2,\"max_notional\":8000.0,\"peak\":7},"
    "{\"unit_pv\":100.0,\"cost_bps\":1.5,\"max_notional\":8000.0,\"peak\":8},"
    "{\"unit_pv\":100.0,\"cost_bps\":1.7,\"max_notional\":8000.0,\"peak\":9},"
    "{\"unit_pv\":100.0,\"cost_bps\":1.9,\"max_notional\":8000.0,\"peak\":10}"
    "]"
    "}";

static void build_portfolio(Bond *bonds, int *n_bonds) {
    uint64_t rng = 0x517CC1B727220A95ULL;
    const int N = 48;
    for (int i = 0; i < N; i++) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        uint64_t r3 = glorp_splitmix64(&rng);
        bonds[i].notional = 50000.0 + (double)(r1 % 25) * 10000.0;
        bonds[i].coupon = 0.0225 + (double)(r2 % 55) * 0.001;
        bonds[i].maturity = 0.5 + (double)(i % 24) * 1.25 + (double)(r3 % 4) * 0.25;
        if (bonds[i].maturity > 30.0) bonds[i].maturity = 30.0;
        bonds[i].spread = 0.0015 + (double)((r1 >> 16) % 24) * 0.0005;
        bonds[i].freq = ((i % 3) == 0) ? 4 : 2;
        bonds[i].callable = ((i % 5) == 0) ? 1 : 0;
    }
    *n_bonds = N;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    cJSON *root = cJSON_Parse(MARKET_JSON);
    if (!root) return 0xBAD00001ULL;

    YieldCurve base_curve;
    cJSON *j_tenors = cJSON_GetObjectItemCaseSensitive(root, "tenors");
    cJSON *j_rates = cJSON_GetObjectItemCaseSensitive(root, "rates");
    for (int k = 0; k < NUM_TENORS; k++) {
        base_curve.tenors[k] = cJSON_GetArrayItem(j_tenors, k)->valuedouble;
        base_curve.base_rates[k] = cJSON_GetArrayItem(j_rates, k)->valuedouble;
    }

    HedgeInst hedges[MAX_HEDGES];
    cJSON *j_hedges = cJSON_GetObjectItemCaseSensitive(root, "hedges");
    for (int j = 0; j < MAX_HEDGES; j++) {
        cJSON *hj = cJSON_GetArrayItem(j_hedges, j);
        hedges[j].unit_pv = cJSON_GetObjectItemCaseSensitive(hj, "unit_pv")->valuedouble;
        hedges[j].cost_bps = cJSON_GetObjectItemCaseSensitive(hj, "cost_bps")->valuedouble;
        hedges[j].max_notional = cJSON_GetObjectItemCaseSensitive(hj, "max_notional")->valuedouble;
        int peak = cJSON_GetObjectItemCaseSensitive(hj, "peak")->valueint;
        for (int k = 0; k < NUM_TENORS; k++) {
            int dist = (k > peak) ? (k - peak) : (peak - k);
            if (dist == 0) hedges[j].krd[k] = 0.78 * base_curve.tenors[peak];
            else if (dist == 1) hedges[j].krd[k] = 0.11 * base_curve.tenors[peak];
            else hedges[j].krd[k] = 0.0;
        }
    }
    cJSON_Delete(root);

    Bond bonds[MAX_BONDS];
    int n_bonds = 0;
    build_portfolio(bonds, &n_bonds);

    uint64_t digest = 0x9E3779B97F4A7C15ULL;

    /* Run base + 3 realistic curve shock regimes: steepener, flattener, butterfly */
    const double regimes[4][3] = {
        { 0.0,    0.0,    0.0 },      /* Base */
        { -0.0040, 0.0005, 0.0060 },  /* Bear steepener */
        {  0.0055, 0.0010, -0.0035 }, /* Bull flattener */
        { -0.0025, 0.0045, -0.0025 }  /* Butterfly twist */
    };

    for (int reg = 0; reg < 4; reg++) {
        YieldCurve yc = base_curve;
        for (int k = 0; k < NUM_TENORS; k++) {
            double w_short = (k < 4) ? (1.0 - (double)k / 4.0) : 0.0;
            double w_belly = (k >= 3 && k <= 7) ? 1.0 - fabs((double)k - 5.0) / 3.0 : 0.0;
            double w_long = (k >= 7) ? (double)(k - 6) / 4.0 : 0.0;
            yc.base_rates[k] += regimes[reg][0] * w_short
                              + regimes[reg][1] * w_belly
                              + regimes[reg][2] * w_long;
        }

        double krd[NUM_TENORS], krc[NUM_TENORS];
        double total_pv = 0.0, eff_dur = 0.0, eff_conv = 0.0;
        compute_portfolio_krd(bonds, n_bonds, &yc, krd, krc, &total_pv, &eff_dur, &eff_conv);

        double target_dv01[NUM_TENORS];
        for (int k = 0; k < NUM_TENORS; k++) {
            target_dv01[k] = krd[k] * total_pv * 1e-4;
        }

        double hedge_notionals[MAX_HEDGES];
        double residual_dv01[NUM_TENORS];
        int iters = solve_hedge_simplex(target_dv01, hedges, hedge_notionals, residual_dv01);

        struct {
            int64_t q_pv;
            int32_t q_dur;
            int32_t q_conv;
            int32_t iters;
            int32_t q_krd[NUM_TENORS];
            int32_t q_res[NUM_TENORS];
            int32_t q_hdg[NUM_TENORS];
        } rec;
        rec.q_pv = (int64_t)floor(total_pv * 100.0 + 0.5);
        rec.q_dur = sat_quantize_i32(eff_dur * 10000.0 + 0.5);
        rec.q_conv = sat_quantize_i32(eff_conv * 100.0 + 0.5);
        rec.iters = iters;

        for (int k = 0; k < NUM_TENORS; k++) {
            rec.q_krd[k] = sat_quantize_i32(krd[k] * 10000.0);
            rec.q_res[k] = sat_quantize_i32(residual_dv01[k] * 100.0);
            rec.q_hdg[k] = sat_quantize_i32(hedge_notionals[k] * 10.0);
        }
        digest = XXH64(&rec, sizeof(rec), digest);
    }

    return digest;
}
