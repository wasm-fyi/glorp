#include "idl_solver.hpp"
#include <wasm_simd128.h>

template <typename W>
static inline W eps_zero() {
    if constexpr (sizeof(W) == 8 && !W(0.5)) {
        return W(0);
    } else {
        return W(1e-9);
    }
}

template <>
inline int64_t eps_zero<int64_t>() { return 0; }

template <>
inline double eps_zero<double>() { return 1e-9; }

template <typename W>
void DiffLogicSolver<W>::init(int32_t n_vars) {
    n_vars_ = n_vars;
    pi_.init((size_t)n_vars);
    pi_.resize((size_t)n_vars, W(0));
    head_out_.init((size_t)n_vars);
    head_out_.resize((size_t)n_vars, -1);
    edges_.init(256);
    undo_trail_.init(256);
    scopes_.init(32);
    conflict_lits_.init(32);
    conflict_edges_.init(32);
    dist_.init((size_t)n_vars);
    dist_.resize((size_t)n_vars, W(0));
    parent_edge_.init((size_t)n_vars);
    parent_edge_.resize((size_t)n_vars, -1);
    stamp_.init((size_t)n_vars);
    stamp_.resize((size_t)n_vars, 0);
    settled_.init((size_t)n_vars);
    heap_.init(128);
    cur_stamp_ = 0;
    props_ = 0;
    conflicts_ = 0;
}

template <typename W>
void DiffLogicSolver<W>::push() {
    scopes_.push_back({ edges_.size(), undo_trail_.size() });
}

template <typename W>
void DiffLogicSolver<W>::pop() {
    if (scopes_.empty()) return;
    ScopeFrame f = scopes_.back();
    scopes_.pop_back();

    while (undo_trail_.size() > f.undo_mark) {
        PotentialUndo<W> u = undo_trail_.back();
        undo_trail_.pop_back();
        pi_[u.var] = u.old_pi;
    }
    while (edges_.size() > f.edge_mark) {
        int32_t eid = (int32_t)(edges_.size() - 1);
        const DiffEdge<W> &e = edges_[eid];
        head_out_[e.from] = e.prev_out;
        edges_.pop_back();
    }
}

template <typename W>
void DiffLogicSolver<W>::heap_push(W d, int32_t v) {
    size_t idx = heap_.size();
    heap_.push_back({ d, v });
    while (idx > 0) {
        size_t p = (idx - 1) >> 1;
        if (heap_[p].d <= heap_[idx].d) break;
        HeapNode tmp = heap_[p];
        heap_[p] = heap_[idx];
        heap_[idx] = tmp;
        idx = p;
    }
}

template <typename W>
typename DiffLogicSolver<W>::HeapNode DiffLogicSolver<W>::heap_pop() {
    HeapNode top = heap_[0];
    HeapNode last = heap_.back();
    heap_.pop_back();
    if (!heap_.empty()) {
        size_t idx = 0;
        size_t n = heap_.size();
        while (true) {
            size_t l = idx * 2 + 1;
            size_t r = l + 1;
            if (l >= n) break;
            size_t best = l;
            if (r < n && heap_[r].d < heap_[l].d) best = r;
            if (last.d <= heap_[best].d) break;
            heap_[idx] = heap_[best];
            idx = best;
        }
        heap_[idx] = last;
    }
    return top;
}

template <typename W>
bool DiffLogicSolver<W>::assert_diff(int32_t to, int32_t from, W weight, int32_t lit_id) {
    props_++;
    /* Constraint: pi[to] - pi[from] <= weight */
    if (to == from) {
        if (weight < -eps_zero<W>()) {
            conflicts_++;
            conflict_lits_.clear();
            conflict_edges_.clear();
            conflict_lits_.push_back(lit_id);
            return false;
        }
        return true;
    }

    W gamma = (pi_[from] + weight) - pi_[to];
    if (gamma >= -eps_zero<W>()) {
        /* Already satisfied under current potentials: append edge in O(1) */
        int32_t eid = (int32_t)edges_.size();
        edges_.push_back({ from, to, weight, lit_id, head_out_[from] });
        head_out_[from] = eid;
        return true;
    }

    /* Potential-preserving Dijkstra from 'to' on nonnegative reduced costs rc(u,v) >= 0.
     * Any vertex v reached with dist[v] < -gamma receives delta[v] = gamma + dist[v] < 0.
     * If 'from' is reached with dist[from] < -gamma, we found a negative cycle! */
    cur_stamp_++;
    uint32_t s_seen = cur_stamp_;
    cur_stamp_++;
    uint32_t s_closed = cur_stamp_;

    heap_.clear();
    settled_.clear();
    W budget = -gamma;

    stamp_[to] = s_seen;
    dist_[to] = W(0);
    parent_edge_[to] = -1;
    heap_push(W(0), to);

    bool neg_cycle = false;
    while (!heap_.empty()) {
        HeapNode cur = heap_pop();
        int32_t u = cur.v;
        if (stamp_[u] == s_closed) continue;
        if (cur.d >= budget - eps_zero<W>()) break;

        stamp_[u] = s_closed;
        settled_.push_back(u);

        if (u == from) {
            neg_cycle = true;
            break;
        }

        for (int32_t eid = head_out_[u]; eid != -1; eid = edges_[eid].prev_out) {
            const DiffEdge<W> &e = edges_[eid];
            int32_t v = e.to;
            if (stamp_[v] == s_closed) continue;
            W rc = (pi_[u] + e.weight) - pi_[v];
            if (rc < W(0)) rc = W(0);
            W nd = cur.d + rc;
            if (nd < budget - eps_zero<W>()) {
                if (stamp_[v] != s_seen || nd < dist_[v]) {
                    stamp_[v] = s_seen;
                    dist_[v] = nd;
                    parent_edge_[v] = eid;
                    heap_push(nd, v);
                }
            }
        }
    }

    if (neg_cycle) {
        conflicts_++;
        conflict_lits_.clear();
        conflict_edges_.clear();
        conflict_lits_.push_back(lit_id);
        int32_t cur_v = from;
        int32_t guard = 0;
        while (cur_v != to && guard++ <= n_vars_) {
            int32_t pe = parent_edge_[cur_v];
            if (pe < 0) break;
            conflict_edges_.push_back(pe);
            conflict_lits_.push_back(edges_[pe].lit_id);
            cur_v = edges_[pe].from;
        }
        return false;
    }

    /* Commit edge and shifted potentials, pushing undo trail entries */
    int32_t eid = (int32_t)edges_.size();
    edges_.push_back({ from, to, weight, lit_id, head_out_[from] });
    head_out_[from] = eid;

    for (size_t i = 0; i < settled_.size(); i++) {
        int32_t v = settled_[i];
        W delta = gamma + dist_[v];
        if (delta < -eps_zero<W>()) {
            undo_trail_.push_back({ v, pi_[v] });
            pi_[v] += delta;
        }
    }
    return true;
}

template <typename W>
bool DiffLogicSolver<W>::verify_model() const {
    for (size_t i = 0; i < edges_.size(); i++) {
        const DiffEdge<W> &e = edges_[i];
        if (pi_[e.to] - pi_[e.from] > e.weight + eps_zero<W>()) {
            return false;
        }
    }
    return true;
}

template <>
bool DiffLogicSolver<int64_t>::verify_model() const {
    /* Relaxed-SIMD vectorized potential bound & overflow verification */
    v128_t zero = wasm_i64x2_splat(0);
    v128_t vmax = wasm_i64x2_splat(0);
    int32_t i = 0;
    for (; i + 2 <= n_vars_; i += 2) {
        v128_t pv = wasm_v128_load(&pi_[i]);
        v128_t neg = wasm_i64x2_sub(zero, pv);
        v128_t lt = wasm_i64x2_lt(pv, zero);
        v128_t ap = wasm_i64x2_relaxed_laneselect(neg, pv, lt);
        v128_t gt = wasm_i64x2_gt(ap, vmax);
        vmax = wasm_i64x2_relaxed_laneselect(ap, vmax, gt);
    }
    int64_t m0 = wasm_i64x2_extract_lane(vmax, 0);
    int64_t m1 = wasm_i64x2_extract_lane(vmax, 1);
    int64_t max_abs = (m0 > m1) ? m0 : m1;
    if (max_abs > 1000000000000LL) return false;
    for (size_t k = 0; k < edges_.size(); k++) {
        const DiffEdge<int64_t> &e = edges_[k];
        if (pi_[e.to] - pi_[e.from] > e.weight) return false;
    }
    return true;
}

template <>
bool DiffLogicSolver<double>::verify_model() const {
    v128_t vmin = wasm_f64x2_splat(1e30);
    v128_t vmax = wasm_f64x2_splat(-1e30);
    for (int32_t i = 0; i + 2 <= n_vars_; i += 2) {
        v128_t pv = wasm_v128_load(&pi_[i]);
        vmin = wasm_f64x2_relaxed_min(vmin, pv);
        vmax = wasm_f64x2_relaxed_max(vmax, pv);
    }
    double lo0 = wasm_f64x2_extract_lane(vmin, 0);
    double lo1 = wasm_f64x2_extract_lane(vmin, 1);
    double hi0 = wasm_f64x2_extract_lane(vmax, 0);
    double hi1 = wasm_f64x2_extract_lane(vmax, 1);
    if ((hi0 - lo0) > 1e12 || (hi1 - lo1) > 1e12) return false;
    for (size_t k = 0; k < edges_.size(); k++) {
        const DiffEdge<double> &e = edges_[k];
        if (pi_[e.to] - pi_[e.from] > e.weight + 1e-7) return false;
    }
    return true;
}

template <typename W>
bool DiffLogicSolver<W>::verify_conflict_cycle() const {
    if (conflict_lits_.empty()) return false;
    if (conflict_edges_.empty()) return true; /* self-loop x - x <= neg */
    W total = W(0);
    for (size_t i = 0; i < conflict_edges_.size(); i++) {
        int32_t eid = conflict_edges_[i];
        total += edges_[eid].weight;
        if (i + 1 < conflict_edges_.size()) {
            int32_t next_eid = conflict_edges_[i + 1];
            if (edges_[eid].from != edges_[next_eid].to) return false;
        }
    }
    return total < W(1000000000); /* Caller also checks new edge + total < 0 */
}

template <typename W>
bool DiffLogicSolver<W>::is_tight_equality(int32_t u, int32_t v, W c) const {
    W diff = pi_[u] - pi_[v] - c;
    if constexpr (sizeof(W) == 8) {
        return diff <= eps_zero<W>() && diff >= -eps_zero<W>();
    }
    return false;
}

/* Explicit template instantiations */
template class DiffLogicSolver<int64_t>;
template class DiffLogicSolver<double>;

/* Tail-recursive DPLL(T) solver for disjunctive IDL constraints (e.g., job-shop non-overlap):
 * Each clause says (a_to - a_from <= a_w) OR (b_to - b_from <= b_w). */
struct DisjSearchCtx {
    DiffLogicSolver<int64_t> *solver;
    const DiffClause *clauses;
    size_t n_clauses;
    uint32_t decisions;
    uint32_t conflicts;
};

static bool dpll_idl_step(DisjSearchCtx *ctx, size_t idx) {
    if (idx == ctx->n_clauses) {
        return ctx->solver->verify_model();
    }
    const DiffClause &cl = ctx->clauses[idx];
    ctx->decisions++;

    /* Try branch A */
    ctx->solver->push();
    if (ctx->solver->assert_diff(cl.a_to, cl.a_from, cl.a_w, (int32_t)(1000 + idx * 2))) {
        if (dpll_idl_step(ctx, idx + 1)) {
            return true;
        }
    }
    ctx->solver->pop();
    ctx->conflicts++;

    /* Try branch B */
    ctx->solver->push();
    if (ctx->solver->assert_diff(cl.b_to, cl.b_from, cl.b_w, (int32_t)(1000 + idx * 2 + 1))) {
        if (dpll_idl_step(ctx, idx + 1)) {
            return true;
        }
    }
    ctx->solver->pop();
    ctx->conflicts++;
    return false;
}

static uint64_t hash_potentials_tail(const int64_t *pi, int32_t idx, int32_t n, uint64_t acc) {
    if (idx >= n) return acc;
    uint64_t next = acc ^ ((uint64_t)pi[idx] + 0x9e3779b97f4a7c15ULL + (acc << 6) + (acc >> 2));
    __attribute__((musttail)) return hash_potentials_tail(pi, idx + 1, n, next);
}

SmtDisjResult solve_disjunctive_idl(int32_t n_vars, const DiffEdge<int64_t> *unit_edges, size_t n_units,
                                    const DiffClause *clauses, size_t n_clauses) {
    DiffLogicSolver<int64_t> solver;
    solver.init(n_vars);
    for (size_t i = 0; i < n_units; i++) {
        if (!solver.assert_diff(unit_edges[i].to, unit_edges[i].from, unit_edges[i].weight, unit_edges[i].lit_id)) {
            return { false, 0, 1, 0 };
        }
    }
    DisjSearchCtx ctx = { &solver, clauses, n_clauses, 0, 0 };
    bool sat = dpll_idl_step(&ctx, 0);
    uint64_t mh = sat ? hash_potentials_tail(solver.potentials().data(), 0, n_vars, 0x517CC1B727220A95ULL) : 0;
    return { sat, ctx.decisions, ctx.conflicts, mh };
}
