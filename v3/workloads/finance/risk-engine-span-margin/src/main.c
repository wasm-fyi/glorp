#include "span.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    CommoditySpec comms[SPAN_NUM_COMMODITIES];
    InterSpreadRule rules[SPAN_NUM_INTER_PAIRS];
    span_init_commodities(comms);
    span_init_inter_rules(rules);

    SpanPosition *positions = (SpanPosition *)glorp_malloc(sizeof(SpanPosition) * SPAN_MAX_POSITIONS);
    uint64_t digest = 0x5350414E5F434D45ULL; /* "SPAN_CME" */

    for (int32_t mode = 0; mode < 3; ++mode) {
        if (mode == 1) {
            /* Elevated implied volatility shock */
            for (int c = 0; c < SPAN_NUM_COMMODITIES; ++c) {
                comms[c].base_vol *= 1.25f;
                comms[c].price_scan_range *= 1.15f;
            }
        }
        int32_t n_pos = span_generate_portfolio(
            0x9123456789ABCDEFULL + (uint64_t)mode * 7919ULL,
            mode,
            comms,
            positions,
            SPAN_MAX_POSITIONS
        );

        SpanMarginReport report;
        span_evaluate_portfolio(comms, rules, positions, n_pos, &report);

        int64_t summary[3];
        summary[0] = (int64_t)(report.total_initial_margin * 100.0f + 0.5f);
        summary[1] = (int64_t)(report.total_maintenance_margin * 100.0f + 0.5f);
        summary[2] = (int64_t)(report.total_inter_credit * 100.0f + 0.5f);
        digest = XXH64(summary, sizeof(summary), digest);

        int64_t per_comm[SPAN_NUM_COMMODITIES * 4];
        for (int c = 0; c < SPAN_NUM_COMMODITIES; ++c) {
            per_comm[c * 4 + 0] = (int64_t)(report.scan_risk[c] * 100.0f + 0.5f);
            per_comm[c * 4 + 1] = (int64_t)(report.intra_spread[c] * 100.0f + 0.5f);
            per_comm[c * 4 + 2] = (int64_t)(report.inter_credit[c] * 100.0f + 0.5f);
            per_comm[c * 4 + 3] = (int64_t)(report.net_option_value[c] * 100.0f + 0.5f);
        }
        digest = XXH64(per_comm, sizeof(per_comm), digest);
    }

    glorp_free(positions);
    return digest;
}
