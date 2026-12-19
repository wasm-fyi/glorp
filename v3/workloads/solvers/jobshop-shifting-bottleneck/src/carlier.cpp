#include "jssp.hpp"

namespace jssp {

// Schrage O(n^2) greedy heuristic for 1 | r_j | L_max:
// At each step, advance current time t to min unscheduled r_j if needed,
// pick ready job with largest tail q_j (tie-break larger p_j, then smaller idx).
static int32_t schrage_sequence(
    const CarlierItem *items,
    int32_t n,
    int32_t *out_seq,
    int32_t *out_start)
{
    bool used[MAX_JOBS];
    for (int32_t i = 0; i < n; ++i) used[i] = false;

    int32_t t = 0;
    int32_t lmax = -INF_TIME;
    for (int32_t step = 0; step < n; ++step) {
        int32_t min_r = INF_TIME;
        for (int32_t i = 0; i < n; ++i) {
            if (!used[i] && items[i].r < min_r) min_r = items[i].r;
        }
        if (t < min_r) t = min_r;

        int32_t best = -1;
        for (int32_t i = 0; i < n; ++i) {
            if (used[i] || items[i].r > t) continue;
            if (best < 0 ||
                items[i].q > items[best].q ||
                (items[i].q == items[best].q && items[i].p > items[best].p)) {
                best = i;
            }
        }
        used[best] = true;
        out_seq[step] = best;
        out_start[step] = t;
        t += items[best].p;
        int32_t c_q = t + items[best].q;
        if (c_q > lmax) lmax = c_q;
    }
    return lmax;
}

// Preemptive Jackson lower bound for 1 | r_j, pmtn | L_max
static int32_t preemptive_jackson_lb(const CarlierItem *items, int32_t n) {
    int32_t rem[MAX_JOBS];
    int32_t r[MAX_JOBS];
    int32_t q[MAX_JOBS];
    for (int32_t i = 0; i < n; ++i) {
        rem[i] = items[i].p;
        r[i] = items[i].r;
        q[i] = items[i].q;
    }

    int32_t t = 0;
    int32_t lb = -INF_TIME;
    int32_t done = 0;
    while (done < n) {
        int32_t next_r = INF_TIME;
        int32_t best = -1;
        for (int32_t i = 0; i < n; ++i) {
            if (rem[i] <= 0) continue;
            if (r[i] <= t) {
                if (best < 0 || q[i] > q[best]) best = i;
            } else if (r[i] < next_r) {
                next_r = r[i];
            }
        }
        if (best < 0) {
            t = next_r;
            continue;
        }
        int32_t dt = rem[best];
        if (next_r < INF_TIME && t + dt > next_r) {
            dt = next_r - t;
        }
        rem[best] -= dt;
        t += dt;
        if (rem[best] == 0) {
            ++done;
            int32_t val = t + q[best];
            if (val > lb) lb = val;
        }
    }
    return lb;
}

struct CarlierSearchCtx {
    int32_t n;
    int32_t ub;
    int32_t best_order[MAX_JOBS];
    int32_t nodes;
    int32_t max_nodes;
};

static void carlier_bnb(CarlierItem *items, CarlierSearchCtx &ctx) {
    if (ctx.nodes >= ctx.max_nodes) return;
    ++ctx.nodes;

    int32_t seq[MAX_JOBS];
    int32_t start[MAX_JOBS];
    int32_t lmax = schrage_sequence(items, ctx.n, seq, start);

    if (lmax < ctx.ub) {
        ctx.ub = lmax;
        for (int32_t i = 0; i < ctx.n; ++i) {
            ctx.best_order[i] = items[seq[i]].op_id;
        }
    }

    int32_t lb_pmtn = preemptive_jackson_lb(items, ctx.n);
    if (lb_pmtn >= ctx.ub) return;

    // Identify critical path block in Schrage sequence:
    // b = last position achieving start[b] + p[seq[b]] + q[seq[b]] == lmax
    int32_t b = -1;
    for (int32_t k = ctx.n - 1; k >= 0; --k) {
        if (start[k] + items[seq[k]].p + items[seq[k]].q == lmax) {
            b = k;
            break;
        }
    }
    if (b < 0) return;

    // a = earliest position <= b forming contiguous block with no idle gap
    int32_t a = b;
    while (a > 0 && start[a] == start[a - 1] + items[seq[a - 1]].p) {
        // Also require r[seq[a]] <= start[a] - already true; check if a-1 could be pushed
        --a;
    }

    // c = largest position in [a, b-1] with q[seq[c]] < q[seq[b]]
    int32_t qb = items[seq[b]].q;
    int32_t c = -1;
    for (int32_t k = b - 1; k >= a; --k) {
        if (items[seq[k]].q < qb) {
            c = k;
            break;
        }
    }
    if (c < 0) return; // Schrage schedule is already proven optimal!

    // Interference set K = {seq[c+1], ..., seq[b]}
    int32_t rK = INF_TIME;
    int32_t qK = INF_TIME;
    int32_t pK = 0;
    for (int32_t k = c + 1; k <= b; ++k) {
        int32_t idx = seq[k];
        if (items[idx].r < rK) rK = items[idx].r;
        if (items[idx].q < qK) qK = items[idx].q;
        pK += items[idx].p;
    }

    int32_t hK = rK + pK + qK;
    int32_t c_idx = seq[c];
    int32_t hK_c = (rK < items[c_idx].r ? rK : items[c_idx].r) +
                   (pK + items[c_idx].p) +
                   (qK < items[c_idx].q ? qK : items[c_idx].q);
    if (hK >= ctx.ub || hK_c >= ctx.ub) return;

    // Branch 1: c before K => increase q[c] = max(q[c], qK + pK)
    int32_t saved_q = items[c_idx].q;
    if (qK + pK > saved_q) {
        items[c_idx].q = qK + pK;
        carlier_bnb(items, ctx);
        items[c_idx].q = saved_q;
    }

    // Branch 2: c after K => increase r[c] = max(r[c], rK + pK)
    int32_t saved_r = items[c_idx].r;
    if (rK + pK > saved_r) {
        items[c_idx].r = rK + pK;
        carlier_bnb(items, ctx);
        items[c_idx].r = saved_r;
    }
}

CarlierSolution solve_carlier_1mach(const CarlierItem *items_in, int32_t n) {
    CarlierItem work[MAX_JOBS];
    for (int32_t i = 0; i < n; ++i) work[i] = items_in[i];

    CarlierSearchCtx ctx;
    ctx.n = n;
    ctx.ub = INF_TIME;
    ctx.nodes = 0;
    ctx.max_nodes = 256;

    carlier_bnb(work, ctx);

    CarlierSolution sol;
    sol.lmax = ctx.ub;
    sol.count = n;
    sol.nodes_explored = ctx.nodes;
    for (int32_t i = 0; i < n; ++i) sol.order[i] = ctx.best_order[i];
    return sol;
}

} // namespace jssp
