#ifndef WALKSAT_PROBSAT_HPP
#define WALKSAT_PROBSAT_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" {
void glorp_heap_reset(void);
void *glorp_malloc(size_t size);
void glorp_free(void *ptr);
void eh_runtime_reset(void);
}

void *operator new(size_t s);
void *operator new[](size_t s);
void operator delete(void *p) noexcept;
void operator delete[](void *p) noexcept;
void operator delete(void *p, size_t) noexcept;
void operator delete[](void *p, size_t) noexcept;

static constexpr uint32_t MAX_BREAK_LUT = 64;

enum class SearchMode : uint8_t {
  WalkSAT = 0,
  ProbSAT = 1,
};

struct SatInstance {
  uint32_t n_vars;
  uint32_t n_clauses;
  int32_t *clauses; // 3 * n_clauses signed 1-based literals
  uint8_t *planted; // n_vars + 1
};

struct SolveOutcome {
  bool solved;
  uint32_t flips;
  uint32_t restarts;
  uint64_t model_hash;
};

struct SatFoundSignal {
  uint32_t flips;
  uint32_t restarts;
};

void build_probsat_lut(float *lut, float cb);
void generate_planted_3sat(SatInstance &inst, uint32_t n_vars, uint32_t n_clauses, uint64_t seed);
bool verify_model(const SatInstance &inst, const uint8_t *assign);
SolveOutcome solve_local_search(const SatInstance &inst, SearchMode mode, const float *prob_lut,
                                uint64_t seed, uint32_t max_flips, uint32_t restart_period);

#endif
