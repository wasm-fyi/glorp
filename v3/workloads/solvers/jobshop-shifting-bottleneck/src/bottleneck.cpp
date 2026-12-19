#include "jssp.hpp"

namespace jssp {

void init_graph(DisjunctiveGraph &g, const Instance &inst) {
    g.num_ops = inst.num_ops;
    g.num_jobs = inst.num_jobs;
    g.num_mach = inst.num_mach;
    g.makespan = 0;

    for (int32_t i = 0; i < inst.num_ops; ++i) {
        int32_t j = inst.ops[i].job;
        int32_t s = inst.ops[i].step;
        g.job_pred[i] = (s > 0) ? inst.job_op[j][s - 1] : -1;
        g.job_succ[i] = (s + 1 < inst.num_mach) ? inst.job_op[j][s + 1] : -1;
        g.mach_pred[i] = -1;
        g.mach_succ[i] = -1;
        g.head[i] = 0;
        g.tail[i] = 0;
        g.topo[i] = i;
    }

    for (int32_t m = 0; m < inst.num_mach; ++m) {
        g.mach_len[m] = inst.mach_cnt[m];
        g.mach_scheduled[m] = false;
        for (int32_t k = 0; k < inst.mach_cnt[m]; ++k) {
            g.mach_seq[m][k] = inst.mach_ops[m][k];
        }
    }
}

void rebuild_machine_links(DisjunctiveGraph &g, int32_t m) {
    int32_t len = g.mach_len[m];
    if (!g.mach_scheduled[m]) {
        for (int32_t k = 0; k < len; ++k) {
            int32_t op = g.mach_seq[m][k];
            g.mach_pred[op] = -1;
            g.mach_succ[op] = -1;
        }
        return;
    }
    for (int32_t k = 0; k < len; ++k) {
        int32_t op = g.mach_seq[m][k];
        g.mach_pred[op] = (k > 0) ? g.mach_seq[m][k - 1] : -1;
        g.mach_succ[op] = (k + 1 < len) ? g.mach_seq[m][k + 1] : -1;
    }
}

// Topological sort + Bellman longest-path forward (heads) and backward (tails)
// Returns false if a cycle exists in the disjunctive graph.
bool eval_longest_paths(DisjunctiveGraph &g, const Instance &inst) {
    int32_t n = g.num_ops;
    int32_t indeg[MAX_OPS];
    int32_t q[MAX_OPS];
    int32_t qh = 0, qt = 0;

    for (int32_t i = 0; i < n; ++i) {
        int32_t d = 0;
        if (g.job_pred[i] >= 0) ++d;
        if (g.mach_pred[i] >= 0) ++d;
        indeg[i] = d;
        g.head[i] = 0;
        g.tail[i] = 0;
        if (d == 0) q[qt++] = i;
    }

    int32_t tcnt = 0;
    while (qh < qt) {
        int32_t u = q[qh++];
        g.topo[tcnt++] = u;
        int32_t finish_u = g.head[u] + inst.ops[u].duration;

        int32_t js = g.job_succ[u];
        if (js >= 0) {
            if (finish_u > g.head[js]) g.head[js] = finish_u;
            if (--indeg[js] == 0) q[qt++] = js;
        }
        int32_t ms = g.mach_succ[u];
        if (ms >= 0) {
            if (finish_u > g.head[ms]) g.head[ms] = finish_u;
            if (--indeg[ms] == 0) q[qt++] = ms;
        }
    }

    if (tcnt != n) return false; // Cycle detected!

    int32_t mk = 0;
    // Backward longest-path pass for tails q_i
    for (int32_t idx = n - 1; idx >= 0; --idx) {
        int32_t u = g.topo[idx];
        int32_t t_u = 0;
        int32_t js = g.job_succ[u];
        if (js >= 0) {
            int32_t cand = inst.ops[js].duration + g.tail[js];
            if (cand > t_u) t_u = cand;
        }
        int32_t ms = g.mach_succ[u];
        if (ms >= 0) {
            int32_t cand = inst.ops[ms].duration + g.tail[ms];
            if (cand > t_u) t_u = cand;
        }
        g.tail[u] = t_u;
        int32_t c_u = g.head[u] + inst.ops[u].duration + t_u;
        if (c_u > mk) mk = c_u;
    }

    // Relaxed SIMD verification pass for max makespan across 4 ops at a time
    v128_t vmax = wasm_i32x4_splat(0);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vh = wasm_v128_load(&g.head[i]);
        v128_t vt = wasm_v128_load(&g.tail[i]);
        v128_t vp = wasm_i32x4_make(
            inst.ops[i].duration,
            inst.ops[i + 1].duration,
            inst.ops[i + 2].duration,
            inst.ops[i + 3].duration);
        v128_t vsum = wasm_i32x4_add(wasm_i32x4_add(vh, vp), vt);
        v128_t gt = wasm_i32x4_gt(vsum, vmax);
        vmax = wasm_i32x4_relaxed_laneselect(vsum, vmax, gt);
    }
    int32_t lane[4];
    wasm_v128_store(lane, vmax);
    for (int k = 0; k < 4; ++k) {
        if (lane[k] > mk) mk = lane[k];
    }
    g.makespan = mk;
    return true;
}

// Re-optimize machine `m` using Carlier's 1|r_j|L_max solver on current graph
static bool optimize_machine(
    DisjunctiveGraph &g,
    const Instance &inst,
    int32_t m,
    CarlierSolution &out_sol)
{
    bool prev_sched = g.mach_scheduled[m];
    int32_t saved_seq[MAX_JOBS];
    int32_t len = g.mach_len[m];
    for (int32_t k = 0; k < len; ++k) saved_seq[k] = g.mach_seq[m][k];

    g.mach_scheduled[m] = false;
    rebuild_machine_links(g, m);
    eval_longest_paths(g, inst);

    CarlierItem items[MAX_JOBS];
    for (int32_t k = 0; k < len; ++k) {
        int32_t op = inst.mach_ops[m][k];
        items[k] = CarlierItem{op, g.head[op], inst.ops[op].duration, g.tail[op]};
    }
    out_sol = solve_carlier_1mach(items, len);

    // Tentatively apply sequence and verify acyclicity
    g.mach_scheduled[m] = true;
    for (int32_t k = 0; k < len; ++k) g.mach_seq[m][k] = out_sol.order[k];
    rebuild_machine_links(g, m);
    if (!eval_longest_paths(g, inst)) {
        // Restore previous state if cycle occurred
        g.mach_scheduled[m] = prev_sched;
        for (int32_t k = 0; k < len; ++k) g.mach_seq[m][k] = saved_seq[k];
        rebuild_machine_links(g, m);
        eval_longest_paths(g, inst);
        return false;
    }
    return true;
}

// Adams-Balas Shifting Bottleneck Procedure with selective re-optimization
int32_t run_shifting_bottleneck(
    DisjunctiveGraph &g,
    const Instance &inst,
    int32_t *out_sb_iters)
{
    init_graph(g, inst);
    eval_longest_paths(g, inst);

    int32_t sched_order[MAX_MACH];
    int32_t sched_cnt = 0;
    int32_t sb_iters = 0;

    for (int32_t step = 0; step < inst.num_mach; ++step) {
        int32_t best_m = -1;
        int32_t best_lmax = -INF_TIME;
        CarlierSolution best_sol;
        best_sol.lmax = 0;
        best_sol.count = 0;
        best_sol.nodes_explored = 0;

        // Evaluate every unscheduled machine as candidate bottleneck
        for (int32_t m = 0; m < inst.num_mach; ++m) {
            if (g.mach_scheduled[m]) continue;
            CarlierItem items[MAX_JOBS];
            int32_t len = g.mach_len[m];
            for (int32_t k = 0; k < len; ++k) {
                int32_t op = inst.mach_ops[m][k];
                items[k] = CarlierItem{op, g.head[op], inst.ops[op].duration, g.tail[op]};
            }
            CarlierSolution sol = solve_carlier_1mach(items, len);
            ++sb_iters;
            if (sol.lmax > best_lmax) {
                best_lmax = sol.lmax;
                best_m = m;
                best_sol = sol;
            }
        }

        if (best_m < 0) break;

        g.mach_scheduled[best_m] = true;
        for (int32_t k = 0; k < best_sol.count; ++k) {
            g.mach_seq[best_m][k] = best_sol.order[k];
        }
        rebuild_machine_links(g, best_m);
        if (!eval_longest_paths(g, inst)) {
            // Fallback to earliest-head (FIFO) order if Carlier induced a cycle
            int32_t len = g.mach_len[best_m];
            g.mach_scheduled[best_m] = false;
            rebuild_machine_links(g, best_m);
            eval_longest_paths(g, inst);
            for (int32_t a = 0; a < len; ++a) {
                for (int32_t b = a + 1; b < len; ++b) {
                    if (g.head[g.mach_seq[best_m][b]] < g.head[g.mach_seq[best_m][a]]) {
                        int32_t tmp = g.mach_seq[best_m][a];
                        g.mach_seq[best_m][a] = g.mach_seq[best_m][b];
                        g.mach_seq[best_m][b] = tmp;
                    }
                }
            }
            g.mach_scheduled[best_m] = true;
            rebuild_machine_links(g, best_m);
            eval_longest_paths(g, inst);
        }

        sched_order[sched_cnt++] = best_m;

        // Re-optimize previously scheduled machines (Adams-Balas local re-sequencing)
        if (sched_cnt > 1 && sched_cnt < inst.num_mach) {
            for (int32_t pass = 0; pass < 1; ++pass) {
                for (int32_t idx = 0; idx < sched_cnt - 1; ++idx) {
                    int32_t rm = sched_order[idx];
                    CarlierSolution rsol;
                    int32_t prev_mk = g.makespan;
                    int32_t saved[MAX_JOBS];
                    for (int32_t k = 0; k < g.mach_len[rm]; ++k) saved[k] = g.mach_seq[rm][k];

                    if (optimize_machine(g, inst, rm, rsol)) {
                        ++sb_iters;
                        if (g.makespan > prev_mk) {
                            // Keep previous if re-optimization did not improve global Cmax
                            for (int32_t k = 0; k < g.mach_len[rm]; ++k) g.mach_seq[rm][k] = saved[k];
                            rebuild_machine_links(g, rm);
                            eval_longest_paths(g, inst);
                        }
                    }
                }
            }
        }
    }

    if (out_sb_iters) *out_sb_iters = sb_iters;
    return g.makespan;
}

} // namespace jssp
