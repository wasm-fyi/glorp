module main;

import morsel;
import hashtable;
import pipeline;
import corpus;

pipeline::FactTable g_fact;
hashtable::DimTable g_dim;
pipeline::PipelineScratch g_scratch;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFuL;
        h *= 1099511628211uL;
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    corpus::populate_database(&g_fact, &g_dim, 0x9876543210abcdefuL);

    pipeline::QueryPlan[4] plans = {
        { { 20200200, 20201400, 300, 3800, 4, 0x55 }, 2, 0x0FF3 },
        { { 20200500, 20201600, 800, 4100, 8, 0xAA }, 4, 0x5555 },
        { { 20200101, 20201200, 150, 2500, 2, 0xFF }, 1, 0x0F0F },
        { { 20200700, 20201799, 1200, 4195, 12, 0x3C }, 5, 0xAAAA }
    };

    ulong h = 0xcbf29ce484222325uL;
    for (uint q = 0; q < 4; q++) {
        pipeline::PipelineStats st = pipeline::execute_push_pipeline(&g_fact, &g_dim, &plans[q], &g_scratch);
        if (q == 0) {
            if (!corpus::verify_scalar_oracle(&g_fact, &g_dim, &plans[q], &st)) {
                return 0xDEAD0001uL;
            }
        }
        h = fnv1a64(h, st.scanned_rows);
        h = fnv1a64(h, st.filtered_rows);
        h = fnv1a64(h, st.joined_rows);
        h = fnv1a64(h, st.total_revenue);
        h = fnv1a64(h, (ulong)st.groups_count);

        for (uint g = 0; g < g_scratch.agg.merged_count; g++) {
            hashtable::AggBucket* b = &g_scratch.agg.merged[g];
            h = fnv1a64(h, (ulong)b.group_key);
            h = fnv1a64(h, b.count);
            h = fnv1a64(h, (ulong)b.sum_revenue);
            h = fnv1a64(h, (ulong)b.sum_qty);
            h = fnv1a64(h, (ulong)b.min_price);
            h = fnv1a64(h, (ulong)b.max_price);
        }
    }
    return h;
}
