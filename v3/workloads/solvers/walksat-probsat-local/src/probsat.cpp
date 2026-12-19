#include "probsat.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

namespace {

inline uint32_t xorshift32(uint32_t &s) {
  s ^= s << 13;
  s ^= s >> 17;
  s ^= s << 5;
  return s;
}

inline uint32_t lit_var(int32_t lit) {
  return static_cast<uint32_t>(lit < 0 ? -lit : lit);
}

inline uint8_t lit_sign(int32_t lit) {
  return lit > 0 ? 1u : 0u;
}

struct SolverState {
  const SatInstance *inst;
  const float *prob_lut;
  SearchMode mode;
  uint32_t rng;
  uint32_t flips_done;
  uint32_t flips_limit;
  uint32_t restart_period;
  uint32_t restarts;
  uint32_t step_budget;

  uint8_t *assign;       // n_vars + 1
  int32_t *break_cnt;    // n_vars + 1 (not strictly needed except telemetry; break computed directly or cached)
  uint8_t *sat_count;    // n_clauses: number of true literals in clause (0..3)
  int32_t *unsat_pos;    // n_clauses: index in unsat_list or -1
  uint32_t *unsat_list;  // n_clauses
  uint32_t unsat_len;

  // CSR positive/negative occurrence lists for fast break/make updates
  uint32_t *pos_off;     // n_vars + 2
  uint32_t *pos_clauses; // <= 3 * n_clauses
  uint32_t *neg_off;     // n_vars + 2
  uint32_t *neg_clauses; // <= 3 * n_clauses

  SolverState(const SatInstance &in, const float *lut, SearchMode m, uint64_t seed,
              uint32_t limit, uint32_t r_period)
      : inst(&in),
        prob_lut(lut),
        mode(m),
        rng(static_cast<uint32_t>(seed ^ (seed >> 32)) | 1u),
        flips_done(0),
        flips_limit(limit),
        restart_period(r_period),
        restarts(0),
        step_budget(0),
        unsat_len(0) {
    uint32_t nv = in.n_vars;
    uint32_t nc = in.n_clauses;
    assign = new uint8_t[nv + 1];
    break_cnt = new int32_t[nv + 1];
    sat_count = new uint8_t[nc];
    unsat_pos = new int32_t[nc];
    unsat_list = new uint32_t[nc];
    pos_off = new uint32_t[nv + 2];
    neg_off = new uint32_t[nv + 2];
    pos_clauses = new uint32_t[nc * 3u];
    neg_clauses = new uint32_t[nc * 3u];

    for (uint32_t i = 0; i <= nv + 1; i++) {
      pos_off[i] = 0;
      neg_off[i] = 0;
    }
    for (uint32_t c = 0; c < nc; c++) {
      for (uint32_t k = 0; k < 3; k++) {
        int32_t lit = in.clauses[c * 3u + k];
        uint32_t v = lit_var(lit);
        if (lit > 0) pos_off[v + 1]++;
        else neg_off[v + 1]++;
      }
    }
    for (uint32_t v = 1; v <= nv; v++) {
      pos_off[v + 1] += pos_off[v];
      neg_off[v + 1] += neg_off[v];
    }
    uint32_t *pos_cur = new uint32_t[nv + 1];
    uint32_t *neg_cur = new uint32_t[nv + 1];
    for (uint32_t v = 0; v <= nv; v++) {
      pos_cur[v] = pos_off[v];
      neg_cur[v] = neg_off[v];
    }
    for (uint32_t c = 0; c < nc; c++) {
      for (uint32_t k = 0; k < 3; k++) {
        int32_t lit = in.clauses[c * 3u + k];
        uint32_t v = lit_var(lit);
        if (lit > 0) pos_clauses[pos_cur[v]++] = c;
        else neg_clauses[neg_cur[v]++] = c;
      }
    }
    delete[] pos_cur;
    delete[] neg_cur;
  }

  ~SolverState() {
    delete[] assign;
    delete[] break_cnt;
    delete[] sat_count;
    delete[] unsat_pos;
    delete[] unsat_list;
    delete[] pos_off;
    delete[] neg_off;
    delete[] pos_clauses;
    delete[] neg_clauses;
  }

  void randomize_assignment() {
    uint32_t nv = inst->n_vars;
    uint32_t nc = inst->n_clauses;
    for (uint32_t v = 1; v <= nv; v++) {
      assign[v] = static_cast<uint8_t>(xorshift32(rng) & 1u);
      break_cnt[v] = 0;
    }
    unsat_len = 0;
    for (uint32_t c = 0; c < nc; c++) {
      uint8_t sc = 0;
      uint32_t true_var = 0;
      for (uint32_t k = 0; k < 3; k++) {
        int32_t lit = inst->clauses[c * 3u + k];
        uint32_t v = lit_var(lit);
        if (assign[v] == lit_sign(lit)) {
          sc++;
          true_var = v;
        }
      }
      sat_count[c] = sc;
      if (sc == 0) {
        unsat_pos[c] = static_cast<int32_t>(unsat_len);
        unsat_list[unsat_len++] = c;
      } else {
        unsat_pos[c] = -1;
        if (sc == 1) break_cnt[true_var]++;
      }
    }
  }

  inline void add_unsat(uint32_t c) {
    if (unsat_pos[c] < 0) {
      unsat_pos[c] = static_cast<int32_t>(unsat_len);
      unsat_list[unsat_len++] = c;
    }
  }

  inline void remove_unsat(uint32_t c) {
    int32_t pos = unsat_pos[c];
    if (pos >= 0) {
      uint32_t last = unsat_list[--unsat_len];
      unsat_list[pos] = last;
      unsat_pos[last] = pos;
      unsat_pos[c] = -1;
    }
  }

  inline uint32_t find_unique_true_var(uint32_t c) const {
    for (uint32_t k = 0; k < 3; k++) {
      int32_t lit = inst->clauses[c * 3u + k];
      uint32_t v = lit_var(lit);
      if (assign[v] == lit_sign(lit)) return v;
    }
    return 0;
  }

  void flip_var(uint32_t v) {
    uint8_t old_val = assign[v];
    assign[v] = old_val ^ 1u;

    // Clauses where v was true -> now loses 1 true lit
    const uint32_t *drop_ptr = old_val ? (pos_clauses + pos_off[v]) : (neg_clauses + neg_off[v]);
    uint32_t drop_len = old_val ? (pos_off[v + 1] - pos_off[v]) : (neg_off[v + 1] - neg_off[v]);
    for (uint32_t i = 0; i < drop_len; i++) {
      uint32_t c = drop_ptr[i];
      uint8_t sc = --sat_count[c];
      if (sc == 0) {
        break_cnt[v]--;
        add_unsat(c);
      } else if (sc == 1) {
        uint32_t uv = find_unique_true_var(c);
        break_cnt[uv]++;
      }
    }

    // Clauses where v was false -> now gains 1 true lit
    const uint32_t *gain_ptr = old_val ? (neg_clauses + neg_off[v]) : (pos_clauses + pos_off[v]);
    uint32_t gain_len = old_val ? (neg_off[v + 1] - neg_off[v]) : (pos_off[v + 1] - pos_off[v]);
    for (uint32_t i = 0; i < gain_len; i++) {
      uint32_t c = gain_ptr[i];
      uint8_t sc = sat_count[c]++;
      if (sc == 0) {
        break_cnt[v]++;
        remove_unsat(c);
      } else if (sc == 1) {
        // Previously unique true var is no longer critical
        for (uint32_t k = 0; k < 3; k++) {
          int32_t lit = inst->clauses[c * 3u + k];
          uint32_t ov = lit_var(lit);
          if (ov != v && assign[ov] == lit_sign(lit)) {
            break_cnt[ov]--;
            break;
          }
        }
      }
    }
  }
};

// Score 4 candidate break counts (3 clause vars + dummy) via Wasm 3.0 relaxed-simd
inline uint32_t pick_probsat_var(SolverState &st, uint32_t c) {
  int32_t l0 = st.inst->clauses[c * 3u + 0];
  int32_t l1 = st.inst->clauses[c * 3u + 1];
  int32_t l2 = st.inst->clauses[c * 3u + 2];
  uint32_t v0 = lit_var(l0);
  uint32_t v1 = lit_var(l1);
  uint32_t v2 = lit_var(l2);

  int32_t b0 = st.break_cnt[v0];
  int32_t b1 = st.break_cnt[v1];
  int32_t b2 = st.break_cnt[v2];
  if (b0 < 0) b0 = 0;
  if (b1 < 0) b1 = 0;
  if (b2 < 0) b2 = 0;
  uint32_t i0 = static_cast<uint32_t>(b0) < MAX_BREAK_LUT ? static_cast<uint32_t>(b0) : MAX_BREAK_LUT - 1u;
  uint32_t i1 = static_cast<uint32_t>(b1) < MAX_BREAK_LUT ? static_cast<uint32_t>(b1) : MAX_BREAK_LUT - 1u;
  uint32_t i2 = static_cast<uint32_t>(b2) < MAX_BREAK_LUT ? static_cast<uint32_t>(b2) : MAX_BREAK_LUT - 1u;

  v128_t w = wasm_f32x4_make(st.prob_lut[i0], st.prob_lut[i1], st.prob_lut[i2], 0.0f);
  v128_t scale = wasm_f32x4_splat(1.0001f);
  v128_t bias = wasm_f32x4_splat(1e-6f);
  v128_t adj = wasm_f32x4_relaxed_madd(w, scale, bias);

  float w0 = wasm_f32x4_extract_lane(adj, 0);
  float w1 = wasm_f32x4_extract_lane(adj, 1);
  float w2 = wasm_f32x4_extract_lane(adj, 2);
  float total = w0 + w1 + w2;
  float r = static_cast<float>(xorshift32(st.rng) & 0x00ffffffu) * (1.0f / 16777216.0f) * total;
  if (r < w0) return v0;
  if (r < w0 + w1) return v1;
  return v2;
}

inline uint32_t pick_walksat_var(SolverState &st, uint32_t c) {
  uint32_t v0 = lit_var(st.inst->clauses[c * 3u + 0]);
  uint32_t v1 = lit_var(st.inst->clauses[c * 3u + 1]);
  uint32_t v2 = lit_var(st.inst->clauses[c * 3u + 2]);
  int32_t b0 = st.break_cnt[v0];
  int32_t b1 = st.break_cnt[v1];
  int32_t b2 = st.break_cnt[v2];

  v128_t breaks = wasm_i32x4_make(b0, b1, b2, 0x7fffffff);
  v128_t zero = wasm_i32x4_splat(0);
  v128_t vars = wasm_i32x4_make(static_cast<int32_t>(v0), static_cast<int32_t>(v1), static_cast<int32_t>(v2), 0);
  v128_t is_neg = wasm_i32x4_lt(breaks, zero);
  breaks = wasm_i32x4_relaxed_laneselect(zero, breaks, is_neg);
  b0 = wasm_i32x4_extract_lane(breaks, 0);
  b1 = wasm_i32x4_extract_lane(breaks, 1);
  b2 = wasm_i32x4_extract_lane(breaks, 2);

  // Freebie move if any variable has break == 0
  if (b0 == 0 || b1 == 0 || b2 == 0) {
    uint32_t cand[3];
    uint32_t cnt = 0;
    if (b0 == 0) cand[cnt++] = static_cast<uint32_t>(wasm_i32x4_extract_lane(vars, 0));
    if (b1 == 0) cand[cnt++] = static_cast<uint32_t>(wasm_i32x4_extract_lane(vars, 1));
    if (b2 == 0) cand[cnt++] = static_cast<uint32_t>(wasm_i32x4_extract_lane(vars, 2));
    return cand[xorshift32(st.rng) % cnt];
  }

  // WalkSAT noise p = 0.45 (~115/256)
  if ((xorshift32(st.rng) & 255u) < 115u) {
    uint32_t idx = xorshift32(st.rng) % 3u;
    return idx == 0 ? v0 : (idx == 1 ? v1 : v2);
  }

  uint32_t best_v = v0;
  int32_t best_b = b0;
  if (b1 < best_b) { best_b = b1; best_v = v1; }
  if (b2 < best_b) { best_v = v2; }
  return best_v;
}

__attribute__((noinline))
bool search_tail_epoch(SolverState &st) {
  if (st.unsat_len == 0) {
    throw SatFoundSignal{st.flips_done, st.restarts};
  }
  if (st.flips_done >= st.flips_limit) {
    return false;
  }
  if (st.step_budget == 0) {
    st.restarts++;
    st.randomize_assignment();
    st.step_budget = st.restart_period;
    if (st.unsat_len == 0) {
      throw SatFoundSignal{st.flips_done, st.restarts};
    }
  }

  uint32_t c = st.unsat_list[xorshift32(st.rng) % st.unsat_len];
  uint32_t v = (st.mode == SearchMode::ProbSAT) ? pick_probsat_var(st, c) : pick_walksat_var(st, c);
  st.flip_var(v);
  st.flips_done++;
  st.step_budget--;

  __attribute__((musttail)) return search_tail_epoch(st);
}

} // namespace

void build_probsat_lut(float *lut, float cb) {
  for (uint32_t b = 0; b < MAX_BREAK_LUT; b++) {
    lut[b] = expf(-cb * static_cast<float>(b));
  }
}

void generate_planted_3sat(SatInstance &inst, uint32_t n_vars, uint32_t n_clauses, uint64_t seed) {
  inst.n_vars = n_vars;
  inst.n_clauses = n_clauses;
  inst.clauses = new int32_t[n_clauses * 3u];
  inst.planted = new uint8_t[n_vars + 1u];

  uint64_t s = seed;
  inst.planted[0] = 0;
  for (uint32_t v = 1; v <= n_vars; v++) {
    inst.planted[v] = static_cast<uint8_t>(glorp_splitmix64(&s) & 1u);
  }

  for (uint32_t c = 0; c < n_clauses; c++) {
    uint32_t v0 = 1u + static_cast<uint32_t>(glorp_splitmix64(&s) % n_vars);
    uint32_t v1 = 1u + static_cast<uint32_t>(glorp_splitmix64(&s) % n_vars);
    while (v1 == v0) v1 = 1u + static_cast<uint32_t>(glorp_splitmix64(&s) % n_vars);
    uint32_t v2 = 1u + static_cast<uint32_t>(glorp_splitmix64(&s) % n_vars);
    while (v2 == v0 || v2 == v1) v2 = 1u + static_cast<uint32_t>(glorp_splitmix64(&s) % n_vars);

    uint32_t vars[3] = {v0, v1, v2};
    uint8_t signs[3];
    bool any_sat = false;
    for (uint32_t k = 0; k < 3; k++) {
      signs[k] = static_cast<uint8_t>(glorp_splitmix64(&s) & 1u);
      if (signs[k] == inst.planted[vars[k]]) any_sat = true;
    }
    if (!any_sat) {
      uint32_t fix_idx = static_cast<uint32_t>(glorp_splitmix64(&s) % 3u);
      signs[fix_idx] = inst.planted[vars[fix_idx]];
    }
    for (uint32_t k = 0; k < 3; k++) {
      int32_t sv = static_cast<int32_t>(vars[k]);
      inst.clauses[c * 3u + k] = signs[k] ? sv : -sv;
    }
  }
}

bool verify_model(const SatInstance &inst, const uint8_t *assign) {
  for (uint32_t c = 0; c < inst.n_clauses; c++) {
    bool sat = false;
    for (uint32_t k = 0; k < 3; k++) {
      int32_t lit = inst.clauses[c * 3u + k];
      uint32_t v = lit_var(lit);
      if (assign[v] == lit_sign(lit)) {
        sat = true;
        break;
      }
    }
    if (!sat) return false;
  }
  return true;
}

SolveOutcome solve_local_search(const SatInstance &inst, SearchMode mode, const float *prob_lut,
                                uint64_t seed, uint32_t max_flips, uint32_t restart_period) {
  SolverState st(inst, prob_lut, mode, seed, max_flips, restart_period);
  try {
    search_tail_epoch(st);
  } catch (const SatFoundSignal &sig) {
    bool ok = verify_model(inst, st.assign);
    uint64_t mh = ok ? XXH64(st.assign + 1, inst.n_vars, seed ^ 0x9e3779b97f4a7c15ULL) : 0xBAD0ULL;
    return SolveOutcome{ok, sig.flips, sig.restarts, mh};
  }
  return SolveOutcome{false, st.flips_done, st.restarts, 0ULL};
}
