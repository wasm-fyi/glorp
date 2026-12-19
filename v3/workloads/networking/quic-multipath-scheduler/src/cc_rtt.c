#include "mpquic.h"

void mp_path_init(mp_path_t *p, uint32_t id, float init_rtt_us, float bw_mbps, uint32_t init_cwnd) {
    memset(p, 0, sizeof(*p));
    p->path_id = id;
    p->state = PATH_ACTIVE;
    p->srtt_us = init_rtt_us;
    p->rttvar_us = init_rtt_us * 0.25f;
    p->min_rtt_us = init_rtt_us;
    p->bw_bps = bw_mbps * 125000.0f; // Mbps -> bytes/sec
    p->cwnd_bytes = init_cwnd;
    p->ssthresh_bytes = 262144u;
    p->pacing_tokens = (int32_t)init_cwnd;
}

void mp_rtt_sample(mp_path_t *p, float sample_us, float ack_delay_us) {
    if (sample_us < p->min_rtt_us) p->min_rtt_us = sample_us;
    float adj = sample_us - ack_delay_us;
    if (adj < p->min_rtt_us) adj = sample_us;
    float diff = adj - p->srtt_us;
    if (diff < 0.0f) diff = -diff;
    p->rttvar_us = 0.75f * p->rttvar_us + 0.25f * diff;
    p->srtt_us = 0.875f * p->srtt_us + 0.125f * adj;
}

void mp_on_ack(mp_path_t *p, uint32_t bytes, float sample_rtt_us) {
    if (p->bytes_in_flight >= bytes) p->bytes_in_flight -= bytes;
    else p->bytes_in_flight = 0;

    p->delivered_bytes += bytes;
    p->pkt_acked++;
    p->loss_ewma *= 0.96f;
    mp_rtt_sample(p, sample_rtt_us, 120.0f);

    if (p->cwnd_bytes < p->ssthresh_bytes) {
        p->cwnd_bytes += bytes;
    } else {
        uint32_t inc = (uint32_t)(((uint64_t)1200u * bytes) / (p->cwnd_bytes > 1200u ? p->cwnd_bytes : 1200u));
        p->cwnd_bytes += (inc > 0u ? inc : 1u);
    }
    if (p->cwnd_bytes > 1048576u) p->cwnd_bytes = 1048576u;
}

void mp_on_loss(mp_path_t *p, uint32_t lost_bytes) {
    if (p->bytes_in_flight >= lost_bytes) p->bytes_in_flight -= lost_bytes;
    else p->bytes_in_flight = 0;

    p->pkt_lost++;
    p->retrans_bytes += lost_bytes;
    p->loss_ewma = 0.85f * p->loss_ewma + 0.15f;

    p->ssthresh_bytes = p->cwnd_bytes / 2u;
    if (p->ssthresh_bytes < 4800u) p->ssthresh_bytes = 4800u;
    p->cwnd_bytes = p->ssthresh_bytes;
}

void mp_refill_pacing(mp_path_t *p, float dt_us) {
    // Relaxed float-to-int conversion via nontrapping-fptoint
    float add_f = (p->bw_bps * dt_us) * 1e-6f * 1.25f;
    if (add_f > 65536.0f) add_f = 65536.0f;
    int32_t add = (int32_t)add_f;
    p->pacing_tokens += add;
    int32_t max_burst = (int32_t)(p->cwnd_bytes < 24000u ? p->cwnd_bytes : 24000u);
    if (p->pacing_tokens > max_burst) p->pacing_tokens = max_burst;
}

/*
 * Vectorized 4-path RTT-weighted min-latency + loss/queuing penalty scorer
 * using Wasm 3.0 relaxed SIMD (`f32x4.relaxed_madd`, `f32x4.relaxed_min`, `i32x4.relaxed_laneselect`).
 */
__attribute__((noinline))
path_pick_t mp_pick_paths_simd(const mp_path_t paths[MP_NUM_PATHS], uint32_t stream_prio, uint32_t pkt_len) {
    float srtt[4], rttvar[4], loss[4], qdelay[4];
    int32_t avail[4];

    for (int i = 0; i < 4; i++) {
        srtt[i] = paths[i].srtt_us;
        rttvar[i] = paths[i].rttvar_us;
        loss[i] = paths[i].loss_ewma;
        // Queueing delay estimate = (in_flight + pkt_len) / bw_bps in microseconds
        float infl = (float)(paths[i].bytes_in_flight + pkt_len);
        qdelay[i] = (infl / (paths[i].bw_bps > 1000.0f ? paths[i].bw_bps : 1000.0f)) * 1e6f;

        bool can_send = (paths[i].state == PATH_ACTIVE || paths[i].state == PATH_DEGRADED) &&
                        (paths[i].bytes_in_flight + pkt_len <= paths[i].cwnd_bytes) &&
                        (paths[i].pacing_tokens >= (int32_t)pkt_len);
        avail[i] = can_send ? -1 : 0;
    }

    v128_t v_srtt   = wasm_v128_load(srtt);
    v128_t v_var    = wasm_v128_load(rttvar);
    v128_t v_loss   = wasm_v128_load(loss);
    v128_t v_qdel   = wasm_v128_load(qdelay);
    v128_t v_avail  = wasm_v128_load(avail);

    // score = 0.5*srtt + 2.0*rttvar + qdelay + loss_weight * loss
    float loss_pen = (stream_prio == 0u) ? 45000.0f : 18000.0f;
    v128_t half_rtt = wasm_f32x4_mul(v_srtt, wasm_f32x4_splat(0.5f));
    v128_t s1 = wasm_f32x4_relaxed_madd(v_var, wasm_f32x4_splat(2.0f), half_rtt);
    v128_t s2 = wasm_f32x4_add(s1, v_qdel);
    v128_t v_score = wasm_f32x4_relaxed_madd(v_loss, wasm_f32x4_splat(loss_pen), s2);

    // Mask unavailable paths with large penalty via relaxed_laneselect
    v128_t v_inf = wasm_f32x4_splat(1.0e9f);
    v128_t v_eff = wasm_i32x4_relaxed_laneselect(v_score, v_inf, v_avail);

    // Also compute quantized integer scores with relaxed_trunc
    v128_t v_iscore = wasm_i32x4_relaxed_trunc_f32x4(v_eff);
    float scores[4];
    int32_t iscores[4];
    wasm_v128_store(scores, v_eff);
    wasm_v128_store(iscores, v_iscore);

    // Use relaxed_min to verify fastest score
    v128_t m1 = wasm_f32x4_relaxed_min(v_eff, wasm_i32x4_shuffle(v_eff, v_eff, 2, 3, 0, 1));
    v128_t m2 = wasm_f32x4_relaxed_min(m1, wasm_i32x4_shuffle(m1, m1, 1, 0, 3, 2));
    float min_score = wasm_f32x4_extract_lane(m2, 0);

    int32_t best = -1;
    int32_t backup = -1;
    int32_t best_i = 0x7fffffff;
    int32_t sec_i = 0x7fffffff;
    for (int i = 0; i < 4; i++) {
        if (avail[i] == 0) continue;
        if (iscores[i] < best_i) {
            sec_i = best_i;
            backup = best;
            best_i = iscores[i];
            best = i;
        } else if (iscores[i] < sec_i) {
            sec_i = iscores[i];
            backup = i;
        }
    }

    path_pick_t res;
    res.best_path = best;
    res.backup_path = backup;
    res.best_score_us = (best >= 0) ? min_score : 1.0e9f;
    return res;
}
