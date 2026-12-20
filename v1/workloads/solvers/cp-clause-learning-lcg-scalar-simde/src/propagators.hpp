#ifndef LCG_PROPAGATORS_HPP
#define LCG_PROPAGATORS_HPP

#include "lcg_solver.hpp"

namespace lcg {

/* 1. Linear Inequality Propagator: sum_i (coeffs[i] * vars[i]) <= rhs
 *    Supports arbitrary positive/negative coefficients and lifted bound explanations!
 */
class LinearLePropagator final : public Propagator {
public:
    Vec<uint16_t> vars;
    Vec<int32_t> coeffs;
    int64_t rhs;

    LinearLePropagator(const Vec<uint16_t> &v, const Vec<int32_t> &c, int64_t r)
        : vars(v), coeffs(c), rhs(r) {}

    bool propagate(LcgSolver &s) override;
    void explain(LcgSolver &s, Lit implied, const Reason &reason,
                 uint32_t pos_limit, Vec<Lit> &out_clause) override;
};

/* 2. Half-Reified Precedence Propagator: (b_var == 1) -> (x + offset <= y)
 *    Paired with its complement (b_var == 0) -> (y + d_y <= x) for disjunctive scheduling.
 */
class ReifiedDiffPropagator final : public Propagator {
public:
    uint16_t b_iv;   /* 0..1 IntVar */
    bool b_pol;      /* true => active when b_iv == 1, false => active when b_iv == 0 */
    uint16_t x_iv;
    uint16_t y_iv;
    int32_t offset;

    ReifiedDiffPropagator(uint16_t b, bool pol, uint16_t x, uint16_t y, int32_t c)
        : b_iv(b), b_pol(pol), x_iv(x), y_iv(y), offset(c) {}

    bool propagate(LcgSolver &s) override;
    void explain(LcgSolver &s, Lit implied, const Reason &reason,
                 uint32_t pos_limit, Vec<Lit> &out_clause) override;
};

/* 3. AllDifferent Global Propagator (value elimination + Hall-interval bounds propagation). */
class AllDifferentPropagator final : public Propagator {
public:
    Vec<uint16_t> vars;

    explicit AllDifferentPropagator(const Vec<uint16_t> &v) : vars(v) {}

    bool propagate(LcgSolver &s) override;
    void explain(LcgSolver &s, Lit implied, const Reason &reason,
                 uint32_t pos_limit, Vec<Lit> &out_clause) override;
};

/* 4. Cumulative Resource Scheduling Propagator:
 *    At every time point t in [0, horizon), sum_{i : s_i <= t < s_i + dur_i} dem_i <= capacity.
 *    Uses Wasm SIMD128 4-wide resource profile accumulation and lazy time-point explanations.
 */
class CumulativePropagator final : public Propagator {
public:
    Vec<uint16_t> start_vars;
    Vec<int32_t> durations;
    Vec<int32_t> demands;
    int32_t capacity;
    int32_t horizon;
    Vec<int32_t> profile; /* padded to multiple of 4 for SIMD128 */

    CumulativePropagator(const Vec<uint16_t> &starts,
                         const Vec<int32_t> &durs,
                         const Vec<int32_t> &dems,
                         int32_t cap,
                         int32_t hor);

    bool propagate(LcgSolver &s) override;
    void explain(LcgSolver &s, Lit implied, const Reason &reason,
                 uint32_t pos_limit, Vec<Lit> &out_clause) override;
};

/* 5. Element Global Propagator: y == table[idx]. */
class ElementPropagator final : public Propagator {
public:
    uint16_t idx_iv;
    uint16_t y_iv;
    Vec<int32_t> table;

    ElementPropagator(uint16_t idx, uint16_t y, const Vec<int32_t> &tbl)
        : idx_iv(idx), y_iv(y), table(tbl) {}

    bool propagate(LcgSolver &s) override;
    void explain(LcgSolver &s, Lit implied, const Reason &reason,
                 uint32_t pos_limit, Vec<Lit> &out_clause) override;
};

/* Helper constructors that register propagators and subscribe all relevant IntVars. */
uint16_t post_linear_le(LcgSolver &s, const Vec<uint16_t> &vars, const Vec<int32_t> &coeffs, int64_t rhs);
uint16_t post_precedence(LcgSolver &s, uint16_t x, int32_t offset, uint16_t y);
uint16_t post_disjunctive(LcgSolver &s, uint16_t x, int32_t dur_x, uint16_t y, int32_t dur_y);
uint16_t post_all_different(LcgSolver &s, const Vec<uint16_t> &vars);
uint16_t post_cumulative(LcgSolver &s, const Vec<uint16_t> &starts, const Vec<int32_t> &durs,
                         const Vec<int32_t> &dems, int32_t cap, int32_t horizon);
uint16_t post_element(LcgSolver &s, uint16_t idx, uint16_t y, const Vec<int32_t> &table);

} // namespace lcg

#endif /* LCG_PROPAGATORS_HPP */
