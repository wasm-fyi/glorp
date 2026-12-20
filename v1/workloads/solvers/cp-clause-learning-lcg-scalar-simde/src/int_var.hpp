#ifndef LCG_INT_VAR_HPP
#define LCG_INT_VAR_HPP

#include "containers.hpp"
#include "sat_types.hpp"

namespace lcg {

class LcgSolver;

struct IntVarData {
    int32_t min_val;
    int32_t max_val;
    int32_t lb;
    int32_t ub;
    /* ge_vars[i] encodes [x >= min_val + 1 + i] for i in [0 .. max_val - min_val - 1] */
    Vec<Var> ge_vars;
    /* eq_vars[i] encodes [x == min_val + i] if direct_encoded */
    Vec<Var> eq_vars;
    bool direct_encoded;
    Vec<uint16_t> bound_props; /* propagators subscribed to lb/ub changes */
    Vec<uint16_t> hole_props;  /* propagators subscribed to eq/hole changes */

    IntVarData()
        : min_val(0), max_val(0), lb(0), ub(0), direct_encoded(false) {}

    inline int32_t domain_span() const { return max_val - min_val + 1; }
    inline bool is_fixed() const { return lb == ub; }

    /* Order literal [x >= v]. */
    Lit ge_lit(int32_t v) const;
    /* Order literal [x <= v] == ~[x >= v + 1]. */
    Lit le_lit(int32_t v) const;
    /* Direct equality literal [x == v] (requires direct_encoded or v at endpoints). */
    Lit eq_lit(int32_t v) const;
};

} // namespace lcg

#endif /* LCG_INT_VAR_HPP */
