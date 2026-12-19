#include "span.h"
#include "glorp_shim.h"

void span_evaluate_portfolio(
    const CommoditySpec comms[SPAN_NUM_COMMODITIES],
    const InterSpreadRule rules[SPAN_NUM_INTER_PAIRS],
    const SpanPosition *positions,
    int32_t n_pos,
    SpanMarginReport *out_report
) {
    float _Alignas(16) comm_scen[SPAN_NUM_COMMODITIES][SPAN_NUM_SCENARIOS];
    float month_delta[SPAN_NUM_COMMODITIES][SPAN_NUM_MONTH_BUCKETS];
    float total_delta[SPAN_NUM_COMMODITIES];
    float som_acc[SPAN_NUM_COMMODITIES];
    float spot_acc[SPAN_NUM_COMMODITIES];
    float nov_acc[SPAN_NUM_COMMODITIES];

    for (int c = 0; c < SPAN_NUM_COMMODITIES; ++c) {
        for (int k = 0; k < SPAN_NUM_SCENARIOS; ++k) comm_scen[c][k] = 0.0f;
        for (int m = 0; m < SPAN_NUM_MONTH_BUCKETS; ++m) month_delta[c][m] = 0.0f;
        total_delta[c] = 0.0f;
        som_acc[c] = 0.0f;
        spot_acc[c] = 0.0f;
        nov_acc[c] = 0.0f;
    }

    PositionRiskArray arr;
    for (int32_t i = 0; i < n_pos; ++i) {
        const SpanPosition *p = &positions[i];
        int32_t cid = p->comm_id;
        span_price_position_16(p, &comms[cid], &arr);

        /* Accumulate 16-scenario risk array via SIMD vector addition */
        for (int g = 0; g < 16; g += 4) {
            v128_t acc = wasm_v128_load(&comm_scen[cid][g]);
            v128_t add = wasm_v128_load(&arr.scen_pnl[g]);
            wasm_v128_store(&comm_scen[cid][g], wasm_f32x4_add(acc, add));
        }

        month_delta[cid][p->month_bucket] += arr.delta;
        total_delta[cid] += arr.delta;
        nov_acc[cid] += arr.base_value;

        if (p->kind != INSTR_FUTURE && p->qty < 0.0f) {
            som_acc[cid] += (-p->qty) * comms[cid].som_rate;
        }
        if (p->month_bucket == 0) {
            float abs_q = (p->qty < 0.0f) ? -p->qty : p->qty;
            spot_acc[cid] += abs_q * comms[cid].spot_month_charge;
        }
    }

    /* 1. Compute Scan Risk (max loss across 16 scenarios) via relaxed_min */
    for (int c = 0; c < SPAN_NUM_COMMODITIES; ++c) {
        v128_t v0 = wasm_v128_load(&comm_scen[c][0]);
        v128_t v1 = wasm_v128_load(&comm_scen[c][4]);
        v128_t v2 = wasm_v128_load(&comm_scen[c][8]);
        v128_t v3 = wasm_v128_load(&comm_scen[c][12]);

        v128_t m01 = wasm_f32x4_relaxed_min(v0, v1);
        v128_t m23 = wasm_f32x4_relaxed_min(v2, v3);
        v128_t mall = wasm_f32x4_relaxed_min(m01, m23);

        v128_t sh1 = wasm_i32x4_shuffle(mall, mall, 2, 3, 0, 1);
        v128_t m2  = wasm_f32x4_relaxed_min(mall, sh1);
        v128_t sh2 = wasm_i32x4_shuffle(m2, m2, 1, 0, 3, 2);
        v128_t m1  = wasm_f32x4_relaxed_min(m2, sh2);
        float worst_pnl = wasm_f32x4_extract_lane(m1, 0);

        float scan = (worst_pnl < 0.0f) ? -worst_pnl : 0.0f;
        out_report->scan_risk[c] = scan;

        /* 2. Intra-Commodity (Calendar) Spread Charge */
        float long_d = 0.0f;
        float short_d = 0.0f;
        for (int m = 0; m < SPAN_NUM_MONTH_BUCKETS; ++m) {
            float d = month_delta[c][m];
            if (d > 0.0f) long_d += d;
            else short_d += -d;
        }
        float spread_pairs = (long_d < short_d) ? long_d : short_d;
        out_report->intra_spread[c] = spread_pairs * comms[c].intra_spread_rate;
        out_report->spot_charge[c] = spot_acc[c];
        out_report->som_floor[c] = som_acc[c];
        out_report->net_option_value[c] = nov_acc[c];
        out_report->inter_credit[c] = 0.0f;
    }

    /* 3. Inter-Commodity Spread Credits (priority-ordered greedy delta offsetting) */
    float rem_delta[SPAN_NUM_COMMODITIES];
    float scan_per_delta[SPAN_NUM_COMMODITIES];
    for (int c = 0; c < SPAN_NUM_COMMODITIES; ++c) {
        rem_delta[c] = total_delta[c];
        float abs_d = (total_delta[c] < 0.0f) ? -total_delta[c] : total_delta[c];
        scan_per_delta[c] = (abs_d > 0.01f) ? (out_report->scan_risk[c] / abs_d) : 0.0f;
    }

    float total_credit = 0.0f;
    for (int r = 0; r < SPAN_NUM_INTER_PAIRS; ++r) {
        int a = rules[r].comm_a;
        int b = rules[r].comm_b;
        float da = rem_delta[a];
        float db = rem_delta[b];
        /* Inter-commodity credit applies when net deltas have opposite signs */
        if ((da > 0.01f && db < -0.01f) || (da < -0.01f && db > 0.01f)) {
            float abs_a = (da < 0.0f) ? -da : da;
            float abs_b = (db < 0.0f) ? -db : db;
            float spreads_a = abs_a / rules[r].ratio_a;
            float spreads_b = abs_b / rules[r].ratio_b;
            float spreads = (spreads_a < spreads_b) ? spreads_a : spreads_b;

            float used_a = spreads * rules[r].ratio_a;
            float used_b = spreads * rules[r].ratio_b;
            rem_delta[a] += (da > 0.0f) ? -used_a : used_a;
            rem_delta[b] += (db > 0.0f) ? -used_b : used_b;

            float cr_a = used_a * scan_per_delta[a] * rules[r].credit_rate;
            float cr_b = used_b * scan_per_delta[b] * rules[r].credit_rate;
            out_report->inter_credit[a] += cr_a;
            out_report->inter_credit[b] += cr_b;
            total_credit += cr_a + cr_b;
        }
    }

    /* 4. Final Margin Aggregation */
    float tot_im = 0.0f;
    for (int c = 0; c < SPAN_NUM_COMMODITIES; ++c) {
        float cr = out_report->inter_credit[c];
        float max_cr = out_report->scan_risk[c] * 0.85f;
        if (cr > max_cr) cr = max_cr;
        out_report->inter_credit[c] = cr;

        float risk_req = out_report->scan_risk[c] + out_report->intra_spread[c]
                       + out_report->spot_charge[c] - cr;
        if (risk_req < out_report->som_floor[c]) {
            risk_req = out_report->som_floor[c];
        }
        /* Initial margin = risk requirement - net option value */
        float comm_im = risk_req - out_report->net_option_value[c];
        if (comm_im < 0.0f) comm_im = 0.0f;
        tot_im += comm_im;
    }

    out_report->total_initial_margin = tot_im;
    out_report->total_maintenance_margin = tot_im * 0.9090909f; /* CME 1.1x IM/MM ratio */
    out_report->total_inter_credit = total_credit;
}
