#include "carr_madan.h"
#include "glorp_shim.h"
#include "cJSON.h"
#include "xxhash.h"
#include "math.h"

/* Market term-structure scenarios encoded as JSON snapshots parsed via cJSON. */
static const char *MARKET_SCENARIOS_JSON =
    "{"
    "  \"desk\": \"vol_exotics_v3\","
    "  \"books\": ["
    "    {\"sym\":\"SPX\", \"spot\":5480.0, \"rate\":0.045, \"div\":0.014, \"t1\":0.05205, \"t2\":0.12877, \"vol1\":0.148, \"vol2\":0.159, \"skew\":-0.082, \"conv\":0.032, \"wing\":0.018, \"n\":128},"
    "    {\"sym\":\"NDX\", \"spot\":19620.0, \"rate\":0.045, \"div\":0.008, \"t1\":0.04384, \"t2\":0.12055, \"vol1\":0.194, \"vol2\":0.205, \"skew\":-0.075, \"conv\":0.029, \"wing\":0.021, \"n\":128},"
    "    {\"sym\":\"RUT\", \"spot\":2185.0, \"rate\":0.045, \"div\":0.012, \"t1\":0.06027, \"t2\":0.13699, \"vol1\":0.226, \"vol2\":0.234, \"skew\":-0.061, \"conv\":0.038, \"wing\":0.025, \"n\":128},"
    "    {\"sym\":\"SX5E\", \"spot\":4980.0, \"rate\":0.031, \"div\":0.028, \"t1\":0.04932, \"t2\":0.12603, \"vol1\":0.162, \"vol2\":0.171, \"skew\":-0.091, \"conv\":0.035, \"wing\":0.019, \"n\":128},"
    "    {\"sym\":\"NKY\", \"spot\":38950.0, \"rate\":0.004, \"div\":0.018, \"t1\":0.05479, \"t2\":0.13151, \"vol1\":0.205, \"vol2\":0.212, \"skew\":-0.068, \"conv\":0.031, \"wing\":0.022, \"n\":128},"
    "    {\"sym\":\"GLD\", \"spot\":242.5, \"rate\":0.045, \"div\":0.000, \"t1\":0.04658, \"t2\":0.12329, \"vol1\":0.155, \"vol2\":0.164, \"skew\":0.018, \"conv\":0.026, \"wing\":0.016, \"n\":128},"
    "    {\"sym\":\"USO\", \"spot\":74.8, \"rate\":0.045, \"div\":0.000, \"t1\":0.05753, \"t2\":0.13425, \"vol1\":0.338, \"vol2\":0.319, \"skew\":-0.095, \"conv\":0.044, \"wing\":0.028, \"n\":160},"
    "    {\"sym\":\"VIX_STRESS\", \"spot\":4120.0, \"rate\":0.045, \"div\":0.015, \"t1\":0.03836, \"t2\":0.11507, \"vol1\":0.415, \"vol2\":0.352, \"skew\":-0.145, \"conv\":0.062, \"wing\":0.035, \"n\":192}"
    "  ]"
    "}";

static double json_num(const cJSON *obj, const char *key, double fallback) {
    const cJSON *item = cJSON_GetObjectItemCaseSensitive(obj, key);
    return (item && cJSON_IsNumber(item)) ? item->valuedouble : fallback;
}

static inline int32_t sat_quantize_i32(double v) {
    /* Non-trapping float-to-int saturation (__builtin_wasm_trunc_saturate_s_i32_f64). */
    return __builtin_wasm_trunc_saturate_s_i32_f64(v);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    cJSON *root = cJSON_Parse(MARKET_SCENARIOS_JSON);
    if (!root) {
        return 0xBAD00001ULL;
    }

    cJSON *books = cJSON_GetObjectItemCaseSensitive(root, "books");
    uint64_t hash = 0x9E3779B97F4A7C15ULL;

    ExpirySurface *near_surf = (ExpirySurface *)glorp_malloc(sizeof(ExpirySurface));
    ExpirySurface *next_surf = (ExpirySurface *)glorp_malloc(sizeof(ExpirySurface));
    if (!near_surf || !next_surf) {
        cJSON_Delete(root);
        return 0xBAD00002ULL;
    }

    cJSON *book = NULL;
    cJSON_ArrayForEach(book, books) {
        double spot = json_num(book, "spot", 100.0);
        double rate = json_num(book, "rate", 0.04);
        double div = json_num(book, "div", 0.01);
        double t1 = json_num(book, "t1", 0.05);
        double t2 = json_num(book, "t2", 0.13);
        double vol1 = json_num(book, "vol1", 0.20);
        double vol2 = json_num(book, "vol2", 0.21);
        double skew = json_num(book, "skew", -0.05);
        double conv = json_num(book, "conv", 0.03);
        double wing = json_num(book, "wing", 0.015);
        int32_t n = sat_quantize_i32(json_num(book, "n", 128.0));

        near_surf->spot = spot;
        near_surf->rate = rate;
        near_surf->div_yield = div;
        near_surf->tte_years = t1;
        near_surf->atm_vol = vol1;
        near_surf->skew = skew;
        near_surf->convexity = conv;
        near_surf->wing = wing;
        near_surf->num_strikes = n;

        next_surf->spot = spot;
        next_surf->rate = rate;
        next_surf->div_yield = div;
        next_surf->tte_years = t2;
        next_surf->atm_vol = vol2;
        next_surf->skew = skew * 0.90;
        next_surf->convexity = conv * 0.85;
        next_surf->wing = wing * 0.90;
        next_surf->num_strikes = n;

        build_option_strip(near_surf, 0.50, 1.55);
        build_option_strip(next_surf, 0.45, 1.65);

        VarianceSwapResult r_near = price_carr_madan_var_swap(near_surf);
        VarianceSwapResult r_next = price_carr_madan_var_swap(next_surf);
        VixInterpResult vix = compute_vix_30d(near_surf, next_surf);

        /* Verify static log-contract hedge across 9 terminal spot scenarios */
        double hedge_err_sum = 0.0;
        for (int32_t s = 0; s < 9; s++) {
            double mult = 0.72 + 0.07 * (double)s;
            hedge_err_sum += evaluate_log_contract_hedge(near_surf, &r_near, spot * mult);
        }

        int64_t summary[8];
        summary[0] = (int64_t)sat_quantize_i32(vix.vix_30d * 10000.0);
        summary[1] = (int64_t)sat_quantize_i32(vix.near_vol * 10000.0);
        summary[2] = (int64_t)sat_quantize_i32(vix.next_vol * 10000.0);
        summary[3] = (int64_t)sat_quantize_i32(vix.fwd_var_30_60 * 10000.0);
        summary[4] = (int64_t)sat_quantize_i32(r_near.fair_var * 1000000.0);
        summary[5] = (int64_t)sat_quantize_i32(r_next.fair_var * 1000000.0);
        summary[6] = (int64_t)sat_quantize_i32(hedge_err_sum * 1000000.0);
        summary[7] = (int64_t)(r_near.active_otm_count * 1000 + r_next.active_otm_count);

        hash = XXH64(summary, sizeof(summary), hash);
    }

    glorp_free(near_surf);
    glorp_free(next_surf);
    cJSON_Delete(root);
    return hash;
}
