#include "cards.hpp"
#include "cfr_solver.hpp"
#include "exploitability.hpp"
#include "glorp_shim.h"
#include "infoset.hpp"
#include "xxhash.h"

#include <stdint.h>
#include <math.h>

namespace {

static inline int32_t round_to_i32(float x) {
    return (x >= 0.0f) ? static_cast<int32_t>(x + 0.5f) : static_cast<int32_t>(x - 0.5f);
}

// Hash all occupied info-set quantized average strategies + solver & exploitability metrics
// into a deterministic XXH3_64bits digest.
uint64_t hash_solution(
    const cfr::InfoSetTable& table,
    const cfr::SolveStats& stats,
    const cfr::ExploitabilityReport& rep,
    uint64_t seed
) {
    // Collect deterministic summary buffer: sort/order by slot index (keys & placement are 100% deterministic)
    uint32_t max_words = 16u + table.count * 6u;
    uint32_t* buf = static_cast<uint32_t*>(glorp_malloc(max_words * sizeof(uint32_t)));
    uint32_t w = 0;

    buf[w++] = static_cast<uint32_t>(seed);
    buf[w++] = static_cast<uint32_t>(seed >> 32);
    buf[w++] = stats.infosets_created;
    buf[w++] = stats.iterations;
    buf[w++] = stats.tree_nodes_visited;
    buf[w++] = stats.simplex_recoveries;

    // Quantize EVs and exploitability to milli-chips (1e-3 chips) for bit-exact V8/Wasmtime agreement
    buf[w++] = static_cast<uint32_t>(round_to_i32(stats.avg_game_value * 1000.0f));
    buf[w++] = static_cast<uint32_t>(round_to_i32(rep.profile_ev_p0 * 1000.0f));
    buf[w++] = static_cast<uint32_t>(round_to_i32(rep.br_val_p0 * 1000.0f));
    buf[w++] = static_cast<uint32_t>(round_to_i32(rep.br_val_p1 * 1000.0f));
    buf[w++] = static_cast<uint32_t>(round_to_i32(rep.exploitability * 1000.0f));

    for (uint32_t i = 0; i < table.capacity; ++i) {
        const cfr::InfoSet& is = table.slots[i];
        if (!is.occupied) continue;
        alignas(16) float avg[4];
        alignas(16) int32_t bps[4];
        cfr::get_average_strategy(&is, is.num_actions, avg);
        cfr::quantize_strategy_bps_simd(avg, bps);
        buf[w++] = static_cast<uint32_t>(is.key ^ (is.key >> 32));
        buf[w++] = is.num_actions;
        buf[w++] = static_cast<uint32_t>(bps[0]);
        buf[w++] = static_cast<uint32_t>(bps[1]);
        buf[w++] = static_cast<uint32_t>(bps[2]);
        buf[w++] = static_cast<uint32_t>(bps[3]);
    }

    return XXH64(buf, w * sizeof(uint32_t), seed);
}

} // namespace

extern "C" uint64_t benchmark(void) {
    // Guarantee 100% pure idempotent execution across repeated calls in same Wasm instance
    glorp_heap_reset();

    uint64_t acc = 0xC4F15017E8202601ULL;

    // 1. Kuhn Poker (exact Nash value = -1/18 = -0.0556, 12 info sets, 1200 CFR+ iterations)
    {
        cfr::InfoSetTable kuhn_tbl;
        kuhn_tbl.init(64);
        cfr::SolveStats st = cfr::solve_cfr_plus(cfr::kKuhnConfig, kuhn_tbl, 1200, 100);
        cfr::ExploitabilityReport rep = cfr::compute_exact_exploitability(cfr::kKuhnConfig, kuhn_tbl);
        acc = hash_solution(kuhn_tbl, st, rep, acc);
    }

    // 2. Leduc Hold'em (6 cards, 2 streets, 288 canonical info sets, 220 CFR+ iterations)
    {
        cfr::InfoSetTable leduc_tbl;
        leduc_tbl.init(1024);
        cfr::SolveStats st = cfr::solve_cfr_plus(cfr::kLeducConfig, leduc_tbl, 220, 30);
        cfr::ExploitabilityReport rep = cfr::compute_exact_exploitability(cfr::kLeducConfig, leduc_tbl);
        acc = hash_solution(leduc_tbl, st, rep, acc);
    }

    // 3. 4-Rank Suit-Isomorphic Micro-Hold'em (12 cards, 2 streets, 4 actions, 24 CFR+ iterations)
    {
        cfr::InfoSetTable micro_tbl;
        micro_tbl.init(16384);
        cfr::SolveStats st = cfr::solve_cfr_plus(cfr::kMicroHoldemConfig, micro_tbl, 24, 4);
        cfr::ExploitabilityReport rep = cfr::compute_exact_exploitability(cfr::kMicroHoldemConfig, micro_tbl);
        acc = hash_solution(micro_tbl, st, rep, acc);
    }

    return acc;
}
