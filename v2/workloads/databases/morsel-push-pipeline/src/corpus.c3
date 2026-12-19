module corpus;

import morsel;
import hashtable;
import pipeline;

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15uL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9uL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebuL;
    return z ^ (z >> 31);
}

fn void populate_database(pipeline::FactTable* fact, hashtable::DimTable* dim, ulong seed) {
    ulong rng = seed ^ 0x243f6a8885a308d3uL;

    dim.cust_count = morsel::DIM_CUST_ROWS;
    for (uint i = 0; i < morsel::DIM_CUST_ROWS; i++) {
        ulong r = splitmix64(&rng);
        dim.cust_key[i] = (int)(i * 3u + 100u);
        dim.cust_tier[i] = (int)(r & 7u);           // 0..7
        dim.cust_nation[i] = (int)((r >> 4) & 15u); // 0..15
    }

    dim.prod_count = morsel::DIM_PROD_ROWS;
    for (uint i = 0; i < morsel::DIM_PROD_ROWS; i++) {
        ulong r = splitmix64(&rng);
        dim.prod_key[i] = (int)(i * 5u + 5000u);
        dim.prod_cat[i] = (int)(r & 15u);           // 0..15
        dim.prod_brand[i] = (int)((r >> 8) & 31u);  // 0..31
    }

    for (uint i = 0; i < morsel::FACT_ROWS; i++) {
        ulong r0 = splitmix64(&rng);
        ulong r1 = splitmix64(&rng);
        uint cidx = (uint)(r0 % (ulong)morsel::DIM_CUST_ROWS);
        uint pidx = (uint)((r0 >> 16) % (ulong)morsel::DIM_PROD_ROWS);

        fact.order_key[i] = (int)(i + 1u);
        fact.cust_key[i]  = dim.cust_key[cidx];
        fact.prod_key[i]  = dim.prod_key[pidx];
        fact.price[i]     = (int)(100u + (uint)((r1) & 4095u));       // 100..4195
        fact.qty[i]       = (int)(1u + (uint)((r1 >> 16) & 31u));     // 1..32
        fact.discount[i]  = (int)((r1 >> 24) & 15u);                  // 0..15%
        fact.ship_date[i] = (int)(20200101u + (uint)((r1 >> 32) % 1800u));
        fact.region[i]    = (int)((r1 >> 48) & 7u);                   // 0..7
    }
}

// Scalar reference oracle verifying total joined rows and total revenue for a plan
fn bool verify_scalar_oracle(
    pipeline::FactTable* fact,
    hashtable::DimTable* dim,
    pipeline::QueryPlan* plan,
    pipeline::PipelineStats* got
) {
    ulong ref_joined = 0;
    long ref_rev = 0;

    for (uint i = 0; i < morsel::FACT_ROWS; i++) {
        int d = fact.ship_date[i];
        int p = fact.price[i];
        int q = fact.qty[i];
        int r = fact.region[i];
        if (d < plan.filter.date_lo || d > plan.filter.date_hi) continue;
        if (p < plan.filter.price_lo || p > plan.filter.price_hi) continue;
        if (q < plan.filter.qty_min) continue;
        if (((uint)plan.filter.region_mask & (1u << ((uint)r & 7u))) == 0) continue;

        int ck = fact.cust_key[i];
        uint cidx = (uint)(ck - 100) / 3u;
        if (cidx >= dim.cust_count || dim.cust_key[cidx] != ck) continue;
        if (dim.cust_tier[cidx] < plan.min_cust_tier) continue;

        int pk = fact.prod_key[i];
        uint pidx = (uint)(pk - 5000) / 5u;
        if (pidx >= dim.prod_count || dim.prod_key[pidx] != pk) continue;
        int cat = dim.prod_cat[pidx];
        if (((uint)plan.allowed_cat_mask & (1u << ((uint)cat & 15u))) == 0) continue;

        long gross = (long)p * (long)q;
        long net = (gross * (100L - (long)fact.discount[i])) / 100L;
        ref_joined++;
        ref_rev += net;
    }
    return got.joined_rows == ref_joined && got.total_revenue == (ulong)ref_rev;
}
