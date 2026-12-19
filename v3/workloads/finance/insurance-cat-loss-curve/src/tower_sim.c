#include "cat_model.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float next_u01(uint64_t *rng) {
    uint64_t r = glorp_splitmix64(rng);
    return (float)((r >> 40) + 1) * (1.0f / 16777218.0f);
}

static inline int sample_poisson(float lambda, uint64_t *rng) {
    float limit = expf(-lambda);
    float prod = 1.0f;
    int k = 0;
    do {
        prod *= next_u01(rng);
        k++;
    } while (prod > limit && k < 24);
    return k - 1;
}

static inline int binary_search_event(const CatEvent *events, float u) {
    int lo = 0;
    int hi = NUM_ELT_EVENTS - 1;
    while (lo < hi) {
        int mid = (lo + hi) >> 1;
        if (events[mid].prob_cdf_end < u) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo;
}

/*
 * Vectorized 4-layer occurrence & aggregate reinsurance cession using Wasm 3.0
 * `relaxed-simd` (`wasm_f32x4_relaxed_madd`, `wasm_f32x4_relaxed_min`,
 * `wasm_f32x4_relaxed_max`, `wasm_i32x4_relaxed_laneselect`).
 */
static inline void eval_layers_simd(
    v128_t v_loss,
    v128_t v_peril_mask_match,
    v128_t v_occ_attach,
    v128_t v_occ_limit,
    v128_t v_agg_ded,
    v128_t v_agg_limit,
    v128_t v_share,
    v128_t v_reinst_rate,
    v128_t v_base_prem,
    v128_t *v_agg_gross_acc,
    v128_t *v_agg_ceded_acc,
    v128_t *v_reinst_prem_acc
) {
    const v128_t v_zero = wasm_f32x4_splat(0.0f);

    /* Occurrence excess: clamp(loss - occ_attach, 0, occ_limit) */
    v128_t v_xs = wasm_f32x4_relaxed_max(wasm_f32x4_sub(v_loss, v_occ_attach), v_zero);
    v128_t v_occ_pay = wasm_f32x4_relaxed_min(v_xs, v_occ_limit);
    v_occ_pay = wasm_i32x4_relaxed_laneselect(v_occ_pay, v_zero, v_peril_mask_match);

    /* Aggregate deductible & aggregate limit tracking across the year */
    v128_t v_prev_gross = *v_agg_gross_acc;
    v128_t v_new_gross = wasm_f32x4_add(v_prev_gross, v_occ_pay);
    *v_agg_gross_acc = v_new_gross;

    v128_t v_above_new = wasm_f32x4_relaxed_max(wasm_f32x4_sub(v_new_gross, v_agg_ded), v_zero);
    v128_t v_above_prev = wasm_f32x4_relaxed_max(wasm_f32x4_sub(v_prev_gross, v_agg_ded), v_zero);
    v128_t v_incr = wasm_f32x4_sub(v_above_new, v_above_prev);

    v128_t v_rem_agg = wasm_f32x4_relaxed_max(wasm_f32x4_sub(v_agg_limit, *v_agg_ceded_acc), v_zero);
    v128_t v_raw_ceded = wasm_f32x4_relaxed_min(v_incr, v_rem_agg);
    v128_t v_net_ceded = wasm_f32x4_mul(v_raw_ceded, v_share);

    *v_agg_ceded_acc = wasm_f32x4_add(*v_agg_ceded_acc, v_raw_ceded);

    /* Reinstatement premium = base_prem * reinst_rate * (raw_ceded / occ_limit) */
    v128_t v_ratio = wasm_f32x4_div(v_raw_ceded, wasm_f32x4_relaxed_max(v_occ_limit, wasm_f32x4_splat(1.0f)));
    v128_t v_prem_factor = wasm_f32x4_mul(v_base_prem, v_reinst_rate);
    *v_reinst_prem_acc = wasm_f32x4_relaxed_madd(v_prem_factor, v_ratio, *v_reinst_prem_acc);
    (void)v_net_ceded;
}

static void radix_sort_f32(float *arr, int n) {
    uint32_t *u = (uint32_t *)arr;
    uint32_t *tmp = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));
    if (!tmp) return;

    for (int shift = 0; shift < 32; shift += 8) {
        uint32_t counts[256] = {0};
        for (int i = 0; i < n; i++) {
            uint32_t key = u[i];
            counts[(key >> shift) & 0xFFu]++;
        }
        uint32_t off = 0;
        for (int b = 0; b < 256; b++) {
            uint32_t c = counts[b];
            counts[b] = off;
            off += c;
        }
        for (int i = 0; i < n; i++) {
            uint32_t key = u[i];
            uint32_t bucket = (key >> shift) & 0xFFu;
            tmp[counts[bucket]++] = key;
        }
        for (int i = 0; i < n; i++) {
            u[i] = tmp[i];
        }
    }
    glorp_free(tmp);
}

void run_cat_simulation(const CatProgram *prog, CatSimSummary *out, uint64_t *curve_hash_out) {
    float *gross_oep = (float *)glorp_malloc(NUM_SIM_YEARS * sizeof(float));
    float *gross_aep = (float *)glorp_malloc(NUM_SIM_YEARS * sizeof(float));
    float *net_oep   = (float *)glorp_malloc(NUM_SIM_YEARS * sizeof(float));
    float *net_aep   = (float *)glorp_malloc(NUM_SIM_YEARS * sizeof(float));

    /* Load first 4 treaty layers into constant SIMD registers */
    const TreatyLayer *L = prog->layers;
    v128_t v_attach = wasm_f32x4_make(L[0].occ_attach, L[1].occ_attach, L[2].occ_attach, L[3].occ_attach);
    v128_t v_limit  = wasm_f32x4_make(L[0].occ_limit,  L[1].occ_limit,  L[2].occ_limit,  L[3].occ_limit);
    v128_t v_aded   = wasm_f32x4_make(L[0].agg_deductible, L[1].agg_deductible, L[2].agg_deductible, L[3].agg_deductible);
    v128_t v_alim   = wasm_f32x4_make(L[0].agg_limit,  L[1].agg_limit,  L[2].agg_limit,  L[3].agg_limit);
    v128_t v_share  = wasm_f32x4_make(L[0].ceded_share, L[1].ceded_share, L[2].ceded_share, L[3].ceded_share);
    v128_t v_reinst = wasm_f32x4_make(L[0].reinstatement_rate, L[1].reinstatement_rate, L[2].reinstatement_rate, L[3].reinstatement_rate);
    v128_t v_bprem  = wasm_f32x4_make(L[0].base_premium, L[1].base_premium, L[2].base_premium, L[3].base_premium);

    uint32_t pm0 = L[0].peril_mask, pm1 = L[1].peril_mask, pm2 = L[2].peril_mask, pm3 = L[3].peril_mask;

    uint64_t rng = 0x5245494e53555245ULL;
    double sum_gross_oep = 0.0, sum_gross_aep = 0.0;
    double sum_net_oep = 0.0, sum_net_aep = 0.0;
    double sum_ceded = 0.0, sum_reinst_prem = 0.0;
    uint64_t total_events = 0;

    for (int yr = 0; yr < NUM_SIM_YEARS; yr++) {
        int n_events = sample_poisson(prog->total_lambda, &rng);
        total_events += (uint64_t)n_events;

        float yr_gross_max = 0.0f, yr_gross_sum = 0.0f;
        float yr_net_max = 0.0f, yr_net_sum = 0.0f;

        v128_t v_agg_gross = wasm_f32x4_splat(0.0f);
        v128_t v_agg_ceded = wasm_f32x4_splat(0.0f);
        v128_t v_reinst_prem = wasm_f32x4_splat(0.0f);

        float tail_gross[2] = {0.0f, 0.0f};
        float tail_ceded[2] = {0.0f, 0.0f};
        float tail_reinst[2] = {0.0f, 0.0f};

        for (int e = 0; e < n_events; e++) {
            float u_ev = next_u01(&rng);
            int idx = binary_search_event(prog->events, u_ev);
            const CatEvent *ev = &prog->events[idx];

            /* Secondary uncertainty using Irwin-Hall approximate normal draw */
            float z = (next_u01(&rng) + next_u01(&rng) + next_u01(&rng) + next_u01(&rng) - 2.0f) * 1.7320508f;
            float loss = ev->mean_loss + z * ev->std_dev;
            if (loss < 0.0f) loss = 0.0f;
            if (loss > ev->exp_value) loss = ev->exp_value;

            uint32_t pbit = 1u << ev->peril_id;
            v128_t v_pmask = wasm_i32x4_make(
                (pm0 & pbit) ? -1 : 0,
                (pm1 & pbit) ? -1 : 0,
                (pm2 & pbit) ? -1 : 0,
                (pm3 & pbit) ? -1 : 0
            );

            v128_t v_prev_c = v_agg_ceded;
            eval_layers_simd(
                wasm_f32x4_splat(loss), v_pmask,
                v_attach, v_limit, v_aded, v_alim, v_share, v_reinst, v_bprem,
                &v_agg_gross, &v_agg_ceded, &v_reinst_prem
            );

            v128_t v_delta_c = wasm_f32x4_mul(wasm_f32x4_sub(v_agg_ceded, v_prev_c), v_share);
            float ceded_ev = wasm_f32x4_extract_lane(v_delta_c, 0) +
                             wasm_f32x4_extract_lane(v_delta_c, 1) +
                             wasm_f32x4_extract_lane(v_delta_c, 2) +
                             wasm_f32x4_extract_lane(v_delta_c, 3);

            /* Scalar evaluation for layers 4..5 (aggregate stop-loss & backup layer) */
            for (int k = 4; k < prog->num_layers; k++) {
                int t = k - 4;
                if ((L[k].peril_mask & pbit) == 0) continue;
                float xs = loss - L[k].occ_attach;
                if (xs < 0.0f) xs = 0.0f;
                if (xs > L[k].occ_limit) xs = L[k].occ_limit;

                float prev_g = tail_gross[t];
                float new_g = prev_g + xs;
                tail_gross[t] = new_g;

                float abv_n = new_g - L[k].agg_deductible;
                if (abv_n < 0.0f) abv_n = 0.0f;
                float abv_p = prev_g - L[k].agg_deductible;
                if (abv_p < 0.0f) abv_p = 0.0f;
                float incr = abv_n - abv_p;

                float rem_lim = L[k].agg_limit - tail_ceded[t];
                if (rem_lim < 0.0f) rem_lim = 0.0f;
                float raw_c = (incr < rem_lim) ? incr : rem_lim;
                tail_ceded[t] += raw_c;
                ceded_ev += raw_c * L[k].ceded_share;

                if (L[k].reinstatement_rate > 0.0f && L[k].occ_limit > 0.0f) {
                    tail_reinst[t] += L[k].base_premium * L[k].reinstatement_rate * (raw_c / L[k].occ_limit);
                }
            }

            float net_ev = loss - ceded_ev;
            if (net_ev < 0.0f) net_ev = 0.0f;

            yr_gross_sum += loss;
            if (loss > yr_gross_max) yr_gross_max = loss;
            yr_net_sum += net_ev;
            if (net_ev > yr_net_max) yr_net_max = net_ev;
        }

        float yr_ceded_tot =
            wasm_f32x4_extract_lane(wasm_f32x4_mul(v_agg_ceded, v_share), 0) +
            wasm_f32x4_extract_lane(wasm_f32x4_mul(v_agg_ceded, v_share), 1) +
            wasm_f32x4_extract_lane(wasm_f32x4_mul(v_agg_ceded, v_share), 2) +
            wasm_f32x4_extract_lane(wasm_f32x4_mul(v_agg_ceded, v_share), 3) +
            tail_ceded[0] * L[4].ceded_share +
            tail_ceded[1] * L[5].ceded_share;

        float yr_reinst_tot =
            wasm_f32x4_extract_lane(v_reinst_prem, 0) +
            wasm_f32x4_extract_lane(v_reinst_prem, 1) +
            wasm_f32x4_extract_lane(v_reinst_prem, 2) +
            wasm_f32x4_extract_lane(v_reinst_prem, 3) +
            tail_reinst[0] + tail_reinst[1];

        gross_oep[yr] = yr_gross_max;
        gross_aep[yr] = yr_gross_sum;
        net_oep[yr]   = yr_net_max;
        net_aep[yr]   = yr_net_sum;

        sum_gross_oep += (double)yr_gross_max;
        sum_gross_aep += (double)yr_gross_sum;
        sum_net_oep   += (double)yr_net_max;
        sum_net_aep   += (double)yr_net_sum;
        sum_ceded     += (double)yr_ceded_tot;
        sum_reinst_prem += (double)yr_reinst_tot;
    }

    radix_sort_f32(gross_oep, NUM_SIM_YEARS);
    radix_sort_f32(gross_aep, NUM_SIM_YEARS);
    radix_sort_f32(net_oep, NUM_SIM_YEARS);
    radix_sort_f32(net_aep, NUM_SIM_YEARS);

    out->gross_oep_aal = sum_gross_oep / (double)NUM_SIM_YEARS;
    out->gross_aep_aal = sum_gross_aep / (double)NUM_SIM_YEARS;
    out->net_oep_aal   = sum_net_oep   / (double)NUM_SIM_YEARS;
    out->net_aep_aal   = sum_net_aep   / (double)NUM_SIM_YEARS;
    out->total_ceded_loss = sum_ceded / (double)NUM_SIM_YEARS;
    out->total_reinst_prem = sum_reinst_prem / (double)NUM_SIM_YEARS;
    out->total_events_drawn = total_events;

    /* 100-yr (99%) and 250-yr (99.6%) return period quantiles */
    int idx_100 = (int)(NUM_SIM_YEARS * 0.99);
    int idx_250 = (int)(NUM_SIM_YEARS * 0.996);
    out->oep_100yr = (double)net_oep[idx_100];
    out->oep_250yr = (double)net_oep[idx_250];
    out->aep_100yr = (double)net_aep[idx_100];
    out->aep_250yr = (double)net_aep[idx_250];

    double tvar_sum = 0.0;
    int tvar_cnt = NUM_SIM_YEARS - idx_250;
    for (int i = idx_250; i < NUM_SIM_YEARS; i++) {
        tvar_sum += (double)net_aep[i];
    }
    out->tvar_250yr_aep = tvar_sum / (double)tvar_cnt;

    /* Quantize key EP curve points into integer cents for bit-exact XXH64 digest */
    uint32_t quantized[64];
    int rp_indices[16] = {
        25000, 37500, 40000, 45000, 47500, 49000, 49500, 49750,
        49800, 49900, 49950, 49980, 49990, 49995, 49998, 49999
    };
    for (int i = 0; i < 16; i++) {
        int k = rp_indices[i];
        quantized[i]      = (uint32_t)(int32_t)(gross_oep[k] * 100.0f);
        quantized[16 + i] = (uint32_t)(int32_t)(gross_aep[k] * 100.0f);
        quantized[32 + i] = (uint32_t)(int32_t)(net_oep[k] * 100.0f);
        quantized[48 + i] = (uint32_t)(int32_t)(net_aep[k] * 100.0f);
    }
    *curve_hash_out = XXH64(quantized, sizeof(quantized), 0x45505f4355525645ULL);

    glorp_free(gross_oep);
    glorp_free(gross_aep);
    glorp_free(net_oep);
    glorp_free(net_aep);
}
