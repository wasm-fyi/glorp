#include "probsat.hpp"
#include "glorp_shim.h"

namespace {

struct InstanceSpec {
  uint32_t n_vars;
  uint32_t n_clauses;
  uint64_t seed;
};

static const InstanceSpec kSpecs[] = {
  {140, 588, 0x1122334455667788ULL},
  {180, 756, 0x2233445566778899ULL},
  {220, 924, 0x33445566778899aaULL},
  {260, 1092, 0x445566778899aabbULL},
};

} // namespace

extern "C" uint64_t benchmark(void) {
  glorp_heap_reset();
  eh_runtime_reset();

  float prob_lut[MAX_BREAK_LUT];
  build_probsat_lut(prob_lut, 2.3f);

  uint64_t digest = glorp_fnv1a64_init();
  for (uint32_t i = 0; i < sizeof(kSpecs) / sizeof(kSpecs[0]); i++) {
    SatInstance inst{};
    generate_planted_3sat(inst, kSpecs[i].n_vars, kSpecs[i].n_clauses, kSpecs[i].seed);

    SolveOutcome r_prob = solve_local_search(inst, SearchMode::ProbSAT, prob_lut,
                                             kSpecs[i].seed ^ 0xa5a5a5a5ULL, 120000u, 15000u);
    SolveOutcome r_walk = solve_local_search(inst, SearchMode::WalkSAT, prob_lut,
                                             kSpecs[i].seed ^ 0x5a5a5a5aULL, 120000u, 15000u);

    digest = glorp_fnv1a64_u64(digest, r_prob.solved ? 1ULL : 0ULL);
    digest = glorp_fnv1a64_u64(digest, r_prob.flips);
    digest = glorp_fnv1a64_u64(digest, r_prob.restarts);
    digest = glorp_fnv1a64_u64(digest, r_prob.model_hash);

    digest = glorp_fnv1a64_u64(digest, r_walk.solved ? 1ULL : 0ULL);
    digest = glorp_fnv1a64_u64(digest, r_walk.flips);
    digest = glorp_fnv1a64_u64(digest, r_walk.restarts);
    digest = glorp_fnv1a64_u64(digest, r_walk.model_hash);

    delete[] inst.clauses;
    delete[] inst.planted;
  }
  return digest;
}
