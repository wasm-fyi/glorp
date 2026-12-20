#ifndef LCG_BENCHMARKS_HPP
#define LCG_BENCHMARKS_HPP

#include <stdint.h>

namespace lcg {

struct BenchDigest {
    uint64_t hash;
    uint64_t total_conflicts;
    uint64_t total_lazy_explanations;
    uint64_t total_learned_clauses;
};

/* Runs the full LCG CP-SAT benchmark suite (RCPSP, JSSP, Weighted Assignment, Graph Coloring),
 * verifies every optimal solution and UNSAT optimality proof, and returns a deterministic digest.
 */
BenchDigest run_lcg_benchmark_suite();

} // namespace lcg

#endif /* LCG_BENCHMARKS_HPP */
