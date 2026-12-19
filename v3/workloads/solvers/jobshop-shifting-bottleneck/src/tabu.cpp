#include "jssp.hpp"

namespace jssp {

struct N5Move {
    int32_t machine;
    int32_t pos_u;     // swap pos_u and pos_u + 1 on `machine`
    int32_t op_u;
    int32_t op_v;
    int32_t est_mk;
    bool    tabu;
};

// Tail-recursive critical path tracer from sink back to source
__attribute__((noinline))
static int32_t trace_critical_tail(
    const DisjunctiveGraph &g,
    const Instance &inst,
    int32_t cur,
    int32_t *crit_path,
    int32_t len)
{
    crit_path[len++] = cur;
    int32_t jp = g.job_pred[cur];
    int32_t mp = g.mach_pred[cur];

    int32_t next = -1;
    if (jp >= 0 && g.head[jp] + inst.ops[jp].duration == g.head[cur]) {
        next = jp;
    } else if (mp >= 0 && g.head[mp] + inst.ops[mp].duration == g.head[cur]) {
        next = mp;
    }
    if (next < 0) return len;

    __attribute__((musttail))
    return trace_critical_tail(g, inst, next, crit_path, len);
}

// Fast Taillard estimate of makespan after swapping adjacent operations (u, v) -> (v, u) on a machine
static int32_t taillard_swap_estimate(
    const DisjunctiveGraph &g,
    const Instance &inst,
    int32_t u,
    int32_t v)
{
    int32_t mp_u = g.mach_pred[u];
    int32_t jp_v = g.job_pred[v];
    int32_t r_v_new = 0;
    if (mp_u >= 0) {
        int32_t c = g.head[mp_u] + inst.ops[mp_u].duration;
        if (c > r_v_new) r_v_new = c;
    }
    if (jp_v >= 0) {
        int32_t c = g.head[jp_v] + inst.ops[jp_v].duration;
        if (c > r_v_new) r_v_new = c;
    }

    int32_t jp_u = g.job_pred[u];
    int32_t r_u_new = r_v_new + inst.ops[v].duration;
    if (jp_u >= 0) {
        int32_t c = g.head[jp_u] + inst.ops[jp_u].duration;
        if (c > r_u_new) r_u_new = c;
    }

    int32_t ms_v = g.mach_succ[v];
    int32_t js_u = g.job_succ[u];
    int32_t q_u_new = 0;
    if (ms_v >= 0) {
        int32_t c = inst.ops[ms_v].duration + g.tail[ms_v];
        if (c > q_u_new) q_u_new = c;
    }
    if (js_u >= 0) {
        int32_t c = inst.ops[js_u].duration + g.tail[js_u];
        if (c > q_u_new) q_u_new = c;
    }

    int32_t js_v = g.job_succ[v];
    int32_t q_v_new = inst.ops[u].duration + q_u_new;
    if (js_v >= 0) {
        int32_t c = inst.ops[js_v].duration + g.tail[js_v];
        if (c > q_v_new) q_v_new = c;
    }

    int32_t c1 = r_v_new + inst.ops[v].duration + q_v_new;
    int32_t c2 = r_u_new + inst.ops[u].duration + q_u_new;
    return (c1 > c2) ? c1 : c2;
}

void run_n5_tabu(
    DisjunctiveGraph &g,
    const Instance &inst,
    int32_t max_iters,
    TabuResult &res)
{
    res.init_makespan = g.makespan;
    res.best_makespan = g.makespan;
    res.iterations = 0;
    res.improvements = 0;
    res.n5_moves_eval = 0;

    for (int32_t m = 0; m < inst.num_mach; ++m) {
        for (int32_t k = 0; k < g.mach_len[m]; ++k) {
            res.best_seq[m][k] = g.mach_seq[m][k];
        }
    }

    // Tabu matrix on glorp heap: tabu_until[op_a * MAX_OPS + op_b]
    int32_t *tabu_until = (int32_t *)glorp_calloc((size_t)(MAX_OPS * MAX_OPS), sizeof(int32_t));

    int32_t op_pos[MAX_OPS];
    int32_t tenure = 8 + (inst.num_jobs + inst.num_mach) / 2;
    int32_t stagnation = 0;

    for (int32_t iter = 1; iter <= max_iters; ++iter) {
        ++res.iterations;

        // Map op -> position on its machine
        for (int32_t m = 0; m < inst.num_mach; ++m) {
            for (int32_t k = 0; k < g.mach_len[m]; ++k) {
                op_pos[g.mach_seq[m][k]] = k;
            }
        }

        // Find critical sink operation
        int32_t sink_op = -1;
        for (int32_t i = 0; i < g.num_ops; ++i) {
            if (g.head[i] + inst.ops[i].duration == g.makespan) {
                sink_op = i;
                break;
            }
        }
        if (sink_op < 0) break;

        int32_t rev_crit[MAX_OPS];
        int32_t clen = trace_critical_tail(g, inst, sink_op, rev_crit, 0);

        // Reverse to forward critical path
        int32_t crit[MAX_OPS];
        for (int32_t i = 0; i < clen; ++i) crit[i] = rev_crit[clen - 1 - i];

        // Extract maximal critical blocks on each machine and generate N5 moves:
        // Only swap first two ops or last two ops of each block of length >= 2!
        N5Move cand[MAX_OPS];
        int32_t ncand = 0;

        int32_t bstart = 0;
        while (bstart < clen) {
            int32_t bm = inst.ops[crit[bstart]].machine;
            int32_t bend = bstart;
            while (bend + 1 < clen && inst.ops[crit[bend + 1]].machine == bm) {
                ++bend;
            }
            int32_t blen = bend - bstart + 1;
            if (blen >= 2) {
                // First pair of block (if not very first block on critical path with job_pred==0, still valid in N5 except block-0 first pair)
                if (bstart > 0) {
                    int32_t u = crit[bstart];
                    int32_t v = crit[bstart + 1];
                    if (op_pos[u] + 1 == op_pos[v]) {
                        cand[ncand++] = N5Move{
                            bm, op_pos[u], u, v,
                            taillard_swap_estimate(g, inst, u, v),
                            (tabu_until[v * MAX_OPS + u] >= iter)
                        };
                    }
                }
                // Last pair of block (if not final block)
                if (bend < clen - 1 && (blen > 2 || bstart == 0)) {
                    int32_t u = crit[bend - 1];
                    int32_t v = crit[bend];
                    if (op_pos[u] + 1 == op_pos[v]) {
                        cand[ncand++] = N5Move{
                            bm, op_pos[u], u, v,
                            taillard_swap_estimate(g, inst, u, v),
                            (tabu_until[v * MAX_OPS + u] >= iter)
                        };
                    }
                }
            }
            bstart = bend + 1;
        }

        if (ncand == 0) break;

        // Pick best admissible N5 move (non-tabu or satisfies aspiration < best_makespan)
        int32_t best_idx = -1;
        int32_t best_score = INF_TIME;
        int32_t fallback_idx = -1;
        int32_t fallback_score = INF_TIME;

        for (int32_t ci = 0; ci < ncand; ++ci) {
            ++res.n5_moves_eval;
            const N5Move &mv = cand[ci];
            if (mv.est_mk < fallback_score) {
                fallback_score = mv.est_mk;
                fallback_idx = ci;
            }
            bool allowed = !mv.tabu || (mv.est_mk < res.best_makespan);
            if (allowed && mv.est_mk < best_score) {
                best_score = mv.est_mk;
                best_idx = ci;
            }
        }
        if (best_idx < 0) best_idx = fallback_idx;

        const N5Move chosen = cand[best_idx];
        // Apply swap on machine `chosen.machine` at `chosen.pos_u`
        int32_t m = chosen.machine;
        int32_t p = chosen.pos_u;
        int32_t tmp = g.mach_seq[m][p];
        g.mach_seq[m][p] = g.mach_seq[m][p + 1];
        g.mach_seq[m][p + 1] = tmp;
        rebuild_machine_links(g, m);
        eval_longest_paths(g, inst);

        // Record tabu tenure for reversing (op_v, op_u)
        tabu_until[chosen.op_u * MAX_OPS + chosen.op_v] = iter + tenure + (iter % 5);

        if (g.makespan < res.best_makespan) {
            res.best_makespan = g.makespan;
            ++res.improvements;
            stagnation = 0;
            for (int32_t mm = 0; mm < inst.num_mach; ++mm) {
                for (int32_t k = 0; k < g.mach_len[mm]; ++k) {
                    res.best_seq[mm][k] = g.mach_seq[mm][k];
                }
            }
        } else {
            ++stagnation;
            if (stagnation >= 45) {
                // Elite intensification restart from best known schedule + perturbation
                for (int32_t mm = 0; mm < inst.num_mach; ++mm) {
                    for (int32_t k = 0; k < g.mach_len[mm]; ++k) {
                        g.mach_seq[mm][k] = res.best_seq[mm][k];
                    }
                    rebuild_machine_links(g, mm);
                }
                eval_longest_paths(g, inst);
                stagnation = 0;
                // Slightly perturb tenure
                tenure = 6 + ((iter + 3) % 9);
            }
        }
    }

    glorp_free(tabu_until);
}

} // namespace jssp
