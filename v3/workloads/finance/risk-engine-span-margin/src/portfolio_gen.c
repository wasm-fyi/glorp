#include "span.h"
#include "glorp_shim.h"

void span_init_commodities(CommoditySpec out[SPAN_NUM_COMMODITIES]) {
    static const CommoditySpec specs[SPAN_NUM_COMMODITIES] = {
        /* Equities */
        { 0,  5420.0f,   50.0f,  260.0f, 0.045f, 0.165f, 450.0f,  125.0f, 180.0f, 0.042f }, /* ES */
        { 1, 19150.0f,   20.0f, 1080.0f, 0.055f, 0.215f, 620.0f,  175.0f, 240.0f, 0.042f }, /* NQ */
        { 2,  2180.0f,   50.0f,  135.0f, 0.050f, 0.230f, 380.0f,  110.0f, 150.0f, 0.042f }, /* RTY */
        /* Rates */
        { 3,   110.5f, 1000.0f,    2.4f, 0.015f, 0.068f, 320.0f,   85.0f, 140.0f, 0.042f }, /* ZN */
        { 4,   118.2f, 1000.0f,    4.1f, 0.020f, 0.095f, 510.0f,  120.0f, 210.0f, 0.042f }, /* ZB */
        { 5,   106.8f, 1000.0f,    1.5f, 0.012f, 0.052f, 220.0f,   65.0f,  95.0f, 0.042f }, /* ZF */
        /* Energy */
        { 6,    74.5f, 1000.0f,    5.8f, 0.075f, 0.340f, 750.0f,  210.0f, 380.0f, 0.042f }, /* CL */
        { 7,     2.85f,10000.0f,   0.38f,0.110f, 0.520f, 640.0f,  190.0f, 320.0f, 0.042f }, /* NG */
        /* Metals & FX */
        { 8,  2640.0f,  100.0f,  115.0f, 0.035f, 0.160f, 540.0f,  160.0f, 260.0f, 0.042f }, /* GC */
        { 9,    31.2f, 5000.0f,    2.6f, 0.060f, 0.285f, 680.0f,  185.0f, 310.0f, 0.042f }, /* SI */
        {10,    1.085f,125000.0f, 0.026f,0.022f, 0.078f, 290.0f,   95.0f, 130.0f, 0.042f }, /* 6E */
        {11,    0.0067f,12500000.0f,0.00022f,0.025f,0.095f,310.0f,100.0f, 145.0f, 0.042f }  /* 6J */
    };
    for (int i = 0; i < SPAN_NUM_COMMODITIES; ++i) {
        out[i] = specs[i];
    }
}

void span_init_inter_rules(InterSpreadRule out[SPAN_NUM_INTER_PAIRS]) {
    static const InterSpreadRule rules[SPAN_NUM_INTER_PAIRS] = {
        { 0, 1, 1.0f, 1.0f, 0.72f }, /* ES vs NQ */
        { 0, 2, 1.0f, 1.3f, 0.65f }, /* ES vs RTY */
        { 3, 4, 1.5f, 1.0f, 0.68f }, /* ZN vs ZB */
        { 3, 5, 1.0f, 1.6f, 0.75f }, /* ZN vs ZF */
        { 6, 7, 1.0f, 1.4f, 0.35f }, /* CL vs NG */
        { 8, 9, 1.0f, 1.2f, 0.58f }, /* GC vs SI */
        {10, 11, 1.0f, 1.1f, 0.42f }, /* 6E vs 6J */
        { 1, 2, 1.0f, 1.4f, 0.55f }  /* NQ vs RTY */
    };
    for (int i = 0; i < SPAN_NUM_INTER_PAIRS; ++i) {
        out[i] = rules[i];
    }
}

int32_t span_generate_portfolio(
    uint64_t seed,
    int32_t mode,
    const CommoditySpec comms[SPAN_NUM_COMMODITIES],
    SpanPosition *out_pos,
    int32_t max_pos
) {
    uint64_t rng = seed;
    int32_t count = 0;
    int32_t target = (max_pos < 168) ? max_pos : 168;

    for (int32_t i = 0; i < target; ++i) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        int32_t comm_id = i % SPAN_NUM_COMMODITIES;
        const CommoditySpec *c = &comms[comm_id];

        SpanPosition p;
        p.comm_id = comm_id;
        p.month_bucket = (int32_t)((r1 >> 4) % SPAN_NUM_MONTH_BUCKETS);

        int32_t kind_sel = (int32_t)(r1 % 5);
        p.kind = (kind_sel == 0) ? INSTR_FUTURE : ((kind_sel <= 2) ? INSTR_CALL : INSTR_PUT);

        float raw_qty = (float)(2 + (int32_t)((r1 >> 12) % 18));
        float sign = ((r2 & 1ULL) == 0ULL) ? 1.0f : -1.0f;
        if (mode == 1 && p.kind != INSTR_FUTURE) {
            /* Short-vol hedge fund stress book */
            sign = ((r2 & 3ULL) == 0ULL) ? 1.0f : -1.0f;
        } else if (mode == 2 && p.kind == INSTR_FUTURE) {
            /* Calendar spread book */
            sign = (p.month_bucket % 2 == 0) ? 1.0f : -1.0f;
        }
        p.qty = raw_qty * sign;

        /* Strike offset between -12% and +12% around underlying price */
        int32_t strike_step = (int32_t)((r2 >> 8) % 9) - 4;
        float moneyness = 1.0f + 0.03f * (float)strike_step;
        p.strike = c->underlying_px * moneyness;
        p.ttm_years = 0.08f + 0.14f * (float)p.month_bucket;
        p.vol_skew = -0.008f * (float)strike_step;

        out_pos[count++] = p;
    }
    return count;
}
