module pipeline;

import morsel;
import hashtable;

struct FactTable {
    int[morsel::FACT_ROWS] order_key;
    int[morsel::FACT_ROWS] cust_key;
    int[morsel::FACT_ROWS] prod_key;
    int[morsel::FACT_ROWS] price;
    int[morsel::FACT_ROWS] qty;
    int[morsel::FACT_ROWS] discount;
    int[morsel::FACT_ROWS] ship_date;
    int[morsel::FACT_ROWS] region;
}

struct QueryPlan {
    morsel::FilterSpec filter;
    int min_cust_tier;
    int allowed_cat_mask;
}

struct PipelineStats {
    ulong scanned_rows;
    ulong filtered_rows;
    ulong joined_rows;
    ulong total_revenue;
    uint groups_count;
}

struct PipelineScratch {
    hashtable::BuildHashTable ht;
    hashtable::AggSink agg;
    morsel::SelectionVec sel;
    morsel::ProbeMatches matches;
}

fn PipelineStats execute_push_pipeline(
    FactTable* fact,
    hashtable::DimTable* dim,
    QueryPlan* plan,
    PipelineScratch* sc
) {
    PipelineStats st;
    st.scanned_rows = 0;
    st.filtered_rows = 0;
    st.joined_rows = 0;
    st.total_revenue = 0;
    st.groups_count = 0;

    // Pipeline 1: Build dimension hash tables + bloom prefilters
    hashtable::init_build_tables(dim, &sc.ht, plan.min_cust_tier, plan.allowed_cat_mask);
    hashtable::agg_sink_reset(&sc.agg);

    // Pipeline 2: Push morsel-by-morsel (1024 tuples each) through scan -> filter -> probe -> expr -> agg sink
    for (uint m = 0; m < morsel::FACT_MORSELS; m++) {
        uint off = m * morsel::MORSEL_SIZE;
        morsel::FactMorselView view;
        view.order_key = &fact.order_key[off];
        view.cust_key  = &fact.cust_key[off];
        view.prod_key  = &fact.prod_key[off];
        view.price     = &fact.price[off];
        view.qty       = &fact.qty[off];
        view.discount  = &fact.discount[off];
        view.ship_date = &fact.ship_date[off];
        view.region    = &fact.region[off];
        view.count     = morsel::MORSEL_SIZE;

        st.scanned_rows += morsel::MORSEL_SIZE;

        morsel::simd_filter_morsel(&view, &plan.filter, &sc.sel);
        st.filtered_rows += (ulong)sc.sel.count;
        if (sc.sel.count == 0) continue;

        hashtable::probe_morsel(&view, &sc.sel, &sc.ht, &sc.matches);
        st.joined_rows += (ulong)sc.matches.count;
        if (sc.matches.count == 0) continue;

        morsel::simd_eval_revenue(&view, &sc.matches);
        hashtable::agg_sink_consume(&sc.agg, &view, dim, &sc.matches);
    }

    hashtable::agg_sink_finalize(&sc.agg);
    st.groups_count = sc.agg.merged_count;
    for (uint g = 0; g < sc.agg.merged_count; g++) {
        st.total_revenue += (ulong)sc.agg.merged[g].sum_revenue;
    }
    return st;
}
