#include "parser_vm.hpp"
#include "tx_store.hpp"
#include "glorp_shim.h"

namespace {

static const char *kPrograms[] = {
  "10 + 20 * 3; (100 - 30) / (5 - 5); $99 + 42; (80 + 10) / (3 - 3); 7 + ! + 9",
  "((1 + 2) * (3 + 4)) / (2 - 2); 12 + @bad; 5 + ? + 1; $1 + $2 + $98; (((((((((1+1))))))))));",
  "((((((((((((((((((((((((((((((1)))))))))))))))))))))))))))))); 200 / (10 - 10); $77 * 3",
  "3 * (4 + 5) - $21; 90 / (6 - 6); 1 + (2 * (3 + !)); 42 + ?; $3 + 8 * 7",
};

} // namespace

extern "C" uint64_t benchmark(void) {
  glorp_heap_reset();
  eh_runtime_reset();

  UnwindTelemetry telem{};
  telem.trace_hash = glorp_fnv1a64_init();

  TxKvStore *store = new TxKvStore();
  store->init(&telem);

  uint64_t digest = glorp_fnv1a64_init();
  for (uint32_t round = 0; round < 6u; round++) {
    for (uint32_t p = 0; p < sizeof(kPrograms) / sizeof(kPrograms[0]); p++) {
      int64_t res = eval_script_program(kPrograms[p], *store, telem);
      digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(res));
    }
    int64_t tower = run_recursive_unwind_tower(16, 8, *store, telem);
    digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(tower));
    digest = glorp_fnv1a64_u64(digest, store->digest());
  }

  // Verify RAII unwinds, multi-catches, rethrows, and exception destructors genuinely occurred
  if (telem.guards_rolled_back < 20u || telem.catches_hit < 30u ||
      telem.rethrows_hit < 10u || telem.exn_destroyed < 20u) {
    return 0xDEAD0000ULL;
  }

  digest = glorp_fnv1a64_u64(digest, telem.trace_hash);
  digest = glorp_fnv1a64_u64(digest, telem.guards_entered);
  digest = glorp_fnv1a64_u64(digest, telem.guards_committed);
  digest = glorp_fnv1a64_u64(digest, telem.guards_rolled_back);
  digest = glorp_fnv1a64_u64(digest, telem.exn_destroyed);
  digest = glorp_fnv1a64_u64(digest, telem.catches_hit);
  digest = glorp_fnv1a64_u64(digest, telem.rethrows_hit);

  delete store;
  return digest;
}
