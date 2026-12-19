#include "tutte.hpp"
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"
#include <math.h>

static inline void hash_i64(XXH64_state_t* st, int64_t v) {
  XXH64_update(st, &v, sizeof(v));
}

static inline void hash_f64_q(XXH64_state_t* st, double x) {
  int64_t q = static_cast<int64_t>(x * 100000.0 + (x >= 0.0 ? 0.5 : -0.5));
  hash_i64(st, q);
}

static bool run_case(
    XXH64_state_t* st,
    Mesh* m,
    WeightScheme scheme,
    double rx,
    double ry,
    double rot) {
  if (__builtin_expect(!extract_ordered_rings_and_boundary(m), 0)) {
    return false;
  }
  Vec2* uv = static_cast<Vec2*>(glorp_malloc(sizeof(Vec2) * m->num_verts));
  for (int32_t i = 0; i < m->num_verts; i++) {
    uv[i] = Vec2{0.0, 0.0};
  }
  pin_convex_boundary(m, uv, rx, ry, rot);
  SparseTutteSystem* sys = assemble_tutte_system(m, uv, scheme);
  TutteResult res = solve_tutte_relaxed_simd(m, sys, uv, 1.0e-10, 2500);

  if (__builtin_expect(res.flipped_tris != 0, 0)) {
    return false;
  }

  hash_i64(st, m->num_verts);
  hash_i64(st, m->num_tris);
  hash_i64(st, res.iterations);
  hash_i64(st, res.flipped_tris);
  hash_f64_q(st, res.dirichlet_energy);
  for (int32_t i = 0; i < m->num_verts; i++) {
    hash_f64_q(st, uv[i].u);
    hash_f64_q(st, uv[i].v);
  }
  return true;
}

extern "C" uint64_t benchmark(void) {
  glorp_heap_reset();

  XXH64_state_t state;
  XXH64_reset(&state, 0x7475747465424152ULL);

  // 1. Uniform Tutte embedding on 22x22 bumped saddle grid -> unit circle
  Mesh* g1 = build_bumped_grid_mesh(22, 22);
  if (!run_case(&state, g1, WeightScheme::Uniform, 1.0, 1.0, 0.15)) return 0ULL;

  // 2. Floater Mean-Value Coordinates embedding on 22x22 bumped saddle grid -> ellipse
  Mesh* g2 = build_bumped_grid_mesh(22, 22);
  if (!run_case(&state, g2, WeightScheme::MeanValue, 1.35, 0.85, 0.4)) return 0ULL;

  // 3. Floater Mean-Value Coordinates on twisted polar spider-web disk (14 rings x 24 sectors)
  Mesh* p1 = build_polar_disk_mesh(14, 24);
  if (!run_case(&state, p1, WeightScheme::MeanValue, 1.0, 1.0, 0.0)) return 0ULL;

  return XXH64_digest(&state);
}
