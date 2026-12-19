#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "solver.hpp"
#include "cnf_suite.hpp"

void* operator new(size_t s) { return glorp_malloc(s); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

using namespace sat;

namespace {

uint64_t run_instance(const CnfInstance& inst, uint64_t tag_id, uint64_t& acc_conflicts, uint64_t& acc_props) {
    CdclSolver solver;
    solver.reset(inst.num_vars);

    bool ok = true;
    for (uint32_t i = 0; i < inst.clauses.size(); ++i) {
        if (!solver.add_clause(inst.clauses[i])) {
            ok = false;
            break;
        }
    }

    Status st = ok ? solver.solve(180000u) : Status::Unsat;

    // Validate expected SAT/UNSAT status when known and verify every SAT model
    if (st == Status::Unknown) {
        __builtin_trap();
    }
    if (inst.expected != Status::Unknown && st != inst.expected) {
        __builtin_trap();
    }
    if (st == Status::Sat && !solver.verify_model(inst.clauses)) {
        __builtin_trap();
    }
    uint64_t valid_flag = 1u;

    const SolverStats& ss = solver.stats();
    acc_conflicts += ss.conflicts;
    acc_props += ss.propagations;

    uint64_t digest = solver.digest_result(st);
    uint64_t rec[5] = {
        tag_id,
        static_cast<uint64_t>(st),
        valid_flag,
        digest,
        ss.minimized_lits ^ (ss.lbd_sum << 17)
    };
    return XXH64(rec, sizeof(rec), 0x9E3779B97F4A7C15ULL ^ tag_id);
}

} // namespace

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark() {
    glorp_heap_reset();

    uint64_t checksum = glorp_fnv1a64_init();
    uint64_t total_conflicts = 0u;
    uint64_t total_props = 0u;

    CnfInstance inst;

    // 1. Pigeonhole Principle PHP(7, 6) - classic resolution UNSAT benchmark
    gen_pigeonhole(inst, 7u, 6u);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 1u, total_conflicts, total_props));

    // 2. Tseitin 4x4 Torus Parity (UNSAT, odd charge)
    gen_tseitin_torus(inst, 4u, 4u, true, 0xC0FFEE1234567890ULL);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 2u, total_conflicts, total_props));

    // 3. Tseitin 5x5 Torus Parity (SAT, even charge)
    gen_tseitin_torus(inst, 5u, 5u, false, 0xA11CE5EED9988776ULL);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 3u, total_conflicts, total_props));

    // 4. Graph 4-Coloring (28 nodes, structured dense SAT)
    gen_graph_k_coloring(inst, 28u, 4u, false, 0x13579BDF2468ACE0ULL);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 4u, total_conflicts, total_props));

    // 5. Graph 4-Coloring with embedded K5 clique (24 nodes, UNSAT)
    gen_graph_k_coloring(inst, 24u, 4u, true, 0xCAFEBABE11223344ULL);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 5u, total_conflicts, total_props));

    // 6. Hardware Formal Equivalence Miter: 6-bit Ripple-Carry vs Carry-Lookahead (UNSAT = equivalent!)
    gen_adder_miter(inst, 6u, false);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 6u, total_conflicts, total_props));

    // 7. Hardware Equivalence Miter with injected single-gate bug (SAT = counterexample!)
    gen_adder_miter(inst, 6u, true);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 7u, total_conflicts, total_props));

    // 8. Bit-blasted 5x5 Multiplier Factorization: X * Y = 437 (19 * 23) (SAT)
    gen_multiplier_factor(inst, 5u, 437u);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 8u, total_conflicts, total_props));

    // 9. Phase-transition Random 3-SAT (n=80, m=340, m/n=4.25) - instance A
    gen_random_3sat(inst, 80u, 340u, 0x3141592653589793ULL);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 9u, total_conflicts, total_props));

    // 10. Phase-transition Random 3-SAT (n=80, m=344, m/n=4.30) - instance B
    gen_random_3sat(inst, 80u, 344u, 0x2718281828459045ULL);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 10u, total_conflicts, total_props));

    // 11. 12-Queens CNF (SAT)
    gen_nqueens(inst, 12u);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 11u, total_conflicts, total_props));

    // 12. 7x7 Partial Latin Square Completion CNF (SAT)
    gen_latin_square(inst, 7u, 0xF00DCAFE87654321ULL);
    checksum = glorp_fnv1a64_u64(checksum, run_instance(inst, 12u, total_conflicts, total_props));

    checksum = glorp_fnv1a64_u64(checksum, total_conflicts);
    checksum = glorp_fnv1a64_u64(checksum, total_props);
    return checksum;
}
