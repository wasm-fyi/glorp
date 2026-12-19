#include "scann.hpp"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
  glorp_heap_reset();

  auto *ds = new scann::Dataset();
  auto *cb = new scann::AvqCodebook();
  auto *idx = new scann::FastScanIndex();
  auto *out_top = reinterpret_cast<scann::Candidate (*)[scann::TOP_K]>(
      glorp_malloc(sizeof(scann::Candidate) * scann::NUM_QUERIES * scann::TOP_K));

  scann::build_dataset(*ds);
  scann::train_avq_codebooks(*ds, *cb);
  scann::build_fastscan_index(*ds, *cb, *idx);

  scann::SearchStats stats{};
  scann::search_batch(*ds, *cb, *idx, out_top, stats);

  uint64_t h = XXH64(out_top, sizeof(scann::Candidate) * scann::NUM_QUERIES * scann::TOP_K, 0x5CA99001ULL);
  h = glorp_fnv1a64_u64(h, stats.total_candidates_scored);
  h = glorp_fnv1a64_u64(h, stats.total_reranked);
  h = glorp_fnv1a64_u64(h, stats.recall_hits);

  uint64_t q_aniso = static_cast<uint64_t>(cb->total_aniso_loss * 100.0);
  uint64_t q_iso = static_cast<uint64_t>(cb->total_iso_loss * 100.0);
  h = glorp_fnv1a64_u64(h, q_aniso ^ (q_iso << 1));

  glorp_free(out_top);
  delete idx;
  delete cb;
  delete ds;
  return h;
}
