#include "rcpsp.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

int compute_cpm_lower_bound(const RCPSPInstance *inst) {
    int es[MAX_JOBS];
    for (int i = 0; i < inst->n_jobs; ++i) {
        int s = 0;
        for (int p = 0; p < inst->pred_cnt[i]; ++p) {
            int pred = inst->preds[i][p];
            int f = es[pred] + inst->dur[pred];
            if (f > s) s = f;
        }
        es[i] = s;
    }
    int max_f = 0;
    for (int i = 0; i < inst->n_jobs; ++i) {
        int f = es[i] + inst->dur[i];
        if (f > max_f) max_f = f;
    }
    return max_f;
}

void build_topo_order(const RCPSPInstance *inst, int *order, uint64_t *rng) {
    int indeg[MAX_JOBS];
    int elig[MAX_JOBS];
    int elig_cnt = 0;
    for (int i = 0; i < inst->n_jobs; ++i) {
        indeg[i] = inst->pred_cnt[i];
        if (indeg[i] == 0) {
            elig[elig_cnt++] = i;
        }
    }
    int pos = 0;
    while (elig_cnt > 0) {
        uint64_t r = glorp_splitmix64(rng);
        int pick = (int)(r % (uint64_t)elig_cnt);
        int j = elig[pick];
        elig[pick] = elig[--elig_cnt];
        order[pos++] = j;

        for (int s = 0; s < inst->succ_cnt[j]; ++s) {
            int v = inst->succs[j][s];
            indeg[v]--;
            if (indeg[v] == 0) {
                elig[elig_cnt++] = v;
            }
        }
    }
}

void serial_sgs_decode(const RCPSPInstance *inst, Schedule *sched) {
    __attribute__((aligned(16))) int32_t sky[MAX_HORIZON][4];
    int h = inst->horizon;
    if (h > MAX_HORIZON) h = MAX_HORIZON;
    for (int t = 0; t < h; ++t) {
        sky[t][0] = 0;
        sky[t][1] = 0;
        sky[t][2] = 0;
        sky[t][3] = 0;
    }

    v128_t vcap = wasm_v128_load(inst->cap);
    int max_finish = 0;

    for (int idx = 0; idx < inst->n_jobs; ++idx) {
        int j = sched->order[idx];
        int es = 0;
        for (int p = 0; p < inst->pred_cnt[j]; ++p) {
            int pred = inst->preds[j][p];
            if (sched->finish[pred] > es) {
                es = sched->finish[pred];
            }
        }

        int dur = inst->dur[j];
        if (dur == 0) {
            sched->start[j] = es;
            sched->finish[j] = es;
            if (es > max_finish) max_finish = es;
            continue;
        }

        v128_t vreq = wasm_v128_load(inst->req[j]);
        int t = es;
        while (t + dur <= h) {
            bool ok = true;
            for (int tau = t; tau < t + dur; ++tau) {
                v128_t vused = wasm_v128_load(sky[tau]);
                v128_t vsum = wasm_i32x4_add(vused, vreq);
                v128_t over = wasm_i32x4_gt(vsum, vcap);
                if (wasm_v128_any_true(over)) {
                    ok = false;
                    // Jump past conflicting tau if possible only after checking
                    break;
                }
            }
            if (ok) break;
            ++t;
        }

        sched->start[j] = t;
        sched->finish[j] = t + dur;
        if (t + dur > max_finish) max_finish = t + dur;

        for (int tau = t; tau < t + dur; ++tau) {
            v128_t vused = wasm_v128_load(sky[tau]);
            v128_t vsum = wasm_i32x4_add(vused, vreq);
            wasm_v128_store(sky[tau], vsum);
        }
    }

    sched->makespan = max_finish;
}

void parallel_sgs_decode(const RCPSPInstance *inst, const int *priority_rank, Schedule *sched) {
    __attribute__((aligned(16))) int32_t sky[MAX_HORIZON][4];
    int h = inst->horizon;
    if (h > MAX_HORIZON) h = MAX_HORIZON;
    for (int t = 0; t < h; ++t) {
        sky[t][0] = 0;
        sky[t][1] = 0;
        sky[t][2] = 0;
        sky[t][3] = 0;
    }

    bool scheduled[MAX_JOBS];
    int pred_rem[MAX_JOBS];
    for (int i = 0; i < inst->n_jobs; ++i) {
        scheduled[i] = false;
        pred_rem[i] = inst->pred_cnt[i];
        sched->start[i] = 0;
        sched->finish[i] = 0;
    }

    v128_t vcap = wasm_v128_load(inst->cap);
    int done = 0;
    int t_now = 0;
    int order_pos = 0;
    int max_finish = 0;

    while (done < inst->n_jobs && t_now < h) {
        // Complete any jobs finishing <= t_now (update pred_rem for newly finished)
        // Track ready jobs whose predecessors all finished <= t_now
        for (;;) {
            int best_j = -1;
            int best_rank = 1000000000;
            for (int j = 0; j < inst->n_jobs; ++j) {
                if (scheduled[j]) continue;
                bool preds_ok = true;
                for (int p = 0; p < inst->pred_cnt[j]; ++p) {
                    int pr = inst->preds[j][p];
                    if (!scheduled[pr] || sched->finish[pr] > t_now) {
                        preds_ok = false;
                        break;
                    }
                }
                if (!preds_ok) continue;

                // Check resource feasibility at [t_now, t_now + dur)
                int dur = inst->dur[j];
                bool res_ok = true;
                if (dur > 0) {
                    v128_t vreq = wasm_v128_load(inst->req[j]);
                    for (int tau = t_now; tau < t_now + dur && tau < h; ++tau) {
                        v128_t vused = wasm_v128_load(sky[tau]);
                        if (wasm_v128_any_true(wasm_i32x4_gt(wasm_i32x4_add(vused, vreq), vcap))) {
                            res_ok = false;
                            break;
                        }
                    }
                }
                if (res_ok && priority_rank[j] < best_rank) {
                    best_rank = priority_rank[j];
                    best_j = j;
                }
            }
            if (best_j < 0) break;

            int dur = inst->dur[best_j];
            scheduled[best_j] = true;
            sched->order[order_pos++] = best_j;
            sched->start[best_j] = t_now;
            sched->finish[best_j] = t_now + dur;
            if (t_now + dur > max_finish) max_finish = t_now + dur;
            done++;
            if (dur > 0) {
                v128_t vreq = wasm_v128_load(inst->req[best_j]);
                for (int tau = t_now; tau < t_now + dur && tau < h; ++tau) {
                    v128_t vused = wasm_v128_load(sky[tau]);
                    wasm_v128_store(sky[tau], wasm_i32x4_add(vused, vreq));
                }
            }
        }
        // Advance t_now to next completion time > t_now, or t_now + 1
        int next_t = h;
        for (int j = 0; j < inst->n_jobs; ++j) {
            if (scheduled[j] && sched->finish[j] > t_now && sched->finish[j] < next_t) {
                next_t = sched->finish[j];
            }
        }
        t_now = (next_t < h) ? next_t : (t_now + 1);
    }

    sched->makespan = max_finish;
}

// Forward-Backward Double Justification (right-shift on reversed DAG, then left-shift)
void double_justify(const RCPSPInstance *inst, Schedule *sched) {
    int n = inst->n_jobs;
    int mspan = sched->makespan;

    // 1. Backward pass: sort activities by decreasing finish time (tie-break: reverse topo order)
    int bwd_order[MAX_JOBS];
    for (int i = 0; i < n; ++i) bwd_order[i] = sched->order[n - 1 - i];
    // Insertion sort by decreasing finish time preserving topological feasibility
    for (int i = 1; i < n; ++i) {
        int key = bwd_order[i];
        int kf = sched->finish[key];
        int p = i - 1;
        while (p >= 0 && sched->finish[bwd_order[p]] < kf) {
            // Only swap past bwd_order[p] if key is not a predecessor of bwd_order[p]
            bool is_pred = false;
            for (int s = 0; s < inst->succ_cnt[key]; ++s) {
                if (inst->succs[key][s] == bwd_order[p]) {
                    is_pred = true;
                    break;
                }
            }
            if (is_pred) break;
            bwd_order[p + 1] = bwd_order[p];
            p--;
        }
        bwd_order[p + 1] = key;
    }

    __attribute__((aligned(16))) int32_t sky[MAX_HORIZON][4];
    int h = (mspan + 2 < MAX_HORIZON) ? (mspan + 2) : MAX_HORIZON;
    for (int t = 0; t < h; ++t) {
        sky[t][0] = sky[t][1] = sky[t][2] = sky[t][3] = 0;
    }
    v128_t vcap = wasm_v128_load(inst->cap);

    int rev_start[MAX_JOBS];
    int rev_finish[MAX_JOBS];
    for (int i = 0; i < n; ++i) { rev_start[i] = 0; rev_finish[i] = 0; }
    for (int idx = 0; idx < n; ++idx) {
        int j = bwd_order[idx];
        int min_rev_start = 0; // in reversed time [0 .. mspan], start_rev = mspan - finish
        for (int s = 0; s < inst->succ_cnt[j]; ++s) {
            int succ = inst->succs[j][s];
            if (rev_finish[succ] > min_rev_start) {
                min_rev_start = rev_finish[succ];
            }
        }
        int dur = inst->dur[j];
        int t = min_rev_start;
        if (dur > 0) {
            v128_t vreq = wasm_v128_load(inst->req[j]);
            while (t + dur <= h) {
                bool ok = true;
                for (int tau = t; tau < t + dur; ++tau) {
                    if (wasm_v128_any_true(wasm_i32x4_gt(wasm_i32x4_add(wasm_v128_load(sky[tau]), vreq), vcap))) {
                        ok = false;
                        break;
                    }
                }
                if (ok) break;
                ++t;
            }
            for (int tau = t; tau < t + dur; ++tau) {
                wasm_v128_store(sky[tau], wasm_i32x4_add(wasm_v128_load(sky[tau]), vreq));
            }
        }
        rev_start[j] = t;
        rev_finish[j] = t + dur;
    }

    // 2. Forward pass: sort by decreasing rev_finish (= increasing right-shifted start)
    for (int i = 0; i < n; ++i) sched->order[i] = bwd_order[n - 1 - i];
    for (int i = 1; i < n; ++i) {
        int key = sched->order[i];
        int krf = rev_finish[key];
        int p = i - 1;
        while (p >= 0 && rev_finish[sched->order[p]] < krf) {
            bool is_succ = false;
            for (int pr = 0; pr < inst->pred_cnt[key]; ++pr) {
                if (inst->preds[key][pr] == sched->order[p]) {
                    is_succ = true;
                    break;
                }
            }
            if (is_succ) break;
            sched->order[p + 1] = sched->order[p];
            p--;
        }
        sched->order[p + 1] = key;
    }
    serial_sgs_decode(inst, sched);
}

bool verify_schedule(const RCPSPInstance *inst, const Schedule *sched) {
    int n = inst->n_jobs;
    bool seen[MAX_JOBS];
    for (int i = 0; i < n; ++i) seen[i] = false;
    for (int i = 0; i < n; ++i) {
        int j = sched->order[i];
        if (j < 0 || j >= n || seen[j]) return false;
        seen[j] = true;
    }
    for (int j = 0; j < n; ++j) {
        if (sched->start[j] < 0 || sched->finish[j] != sched->start[j] + inst->dur[j]) return false;
        if (sched->finish[j] > sched->makespan) return false;
        for (int p = 0; p < inst->pred_cnt[j]; ++p) {
            if (sched->start[j] < sched->finish[inst->preds[j][p]]) return false;
        }
    }
    for (int t = 0; t < sched->makespan; ++t) {
        int used[NUM_RES] = {0, 0, 0, 0};
        for (int j = 0; j < n; ++j) {
            if (sched->start[j] <= t && t < sched->finish[j]) {
                for (int r = 0; r < NUM_RES; ++r) {
                    used[r] += inst->req[j][r];
                }
            }
        }
        for (int r = 0; r < NUM_RES; ++r) {
            if (used[r] > inst->cap[r]) return false;
        }
    }
    return true;
}

uint64_t skyline_energy_simd(const RCPSPInstance *inst, const Schedule *sched) {
    __attribute__((aligned(16))) int32_t sky[MAX_HORIZON][4];
    int m = sched->makespan;
    if (m > MAX_HORIZON) m = MAX_HORIZON;
    for (int t = 0; t < m; ++t) {
        sky[t][0] = sky[t][1] = sky[t][2] = sky[t][3] = 0;
    }
    for (int j = 0; j < inst->n_jobs; ++j) {
        v128_t vreq = wasm_v128_load(inst->req[j]);
        for (int t = sched->start[j]; t < sched->finish[j] && t < m; ++t) {
            wasm_v128_store(sky[t], wasm_i32x4_add(wasm_v128_load(sky[t]), vreq));
        }
    }
    v128_t vcap = wasm_v128_load(inst->cap);
    v128_t vhalf_cap = wasm_i32x4_shr(vcap, 1);
    v128_t vone = wasm_i32x4_splat(1);
    v128_t vtwo = wasm_i32x4_splat(2);
    uint64_t energy = 0;
    for (int t = 0; t < m; ++t) {
        v128_t vused = wasm_v128_load(sky[t]);
        v128_t high_mask = wasm_i32x4_gt(vused, vhalf_cap);
        v128_t weight = wasm_i32x4_relaxed_laneselect(vtwo, vone, high_mask);
        v128_t prod = wasm_i32x4_mul(vused, weight);
        energy += (uint64_t)(wasm_i32x4_extract_lane(prod, 0) +
                             wasm_i32x4_extract_lane(prod, 1) +
                             wasm_i32x4_extract_lane(prod, 2) +
                             wasm_i32x4_extract_lane(prod, 3));
    }
    return energy;
}
