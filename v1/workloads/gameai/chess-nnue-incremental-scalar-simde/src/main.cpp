#include "bitboard.hpp"
#include "nnue.hpp"
#include "search.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

// Diverse suite of 8 canonical tactical, positional, and endgame FEN positions
static const char *BENCH_FENS[8] = {
    // 0. Kiwipete (castling, en passant, tactical captures, promotions)
    "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
    // 1. Sicilian Najdorf sharp middlegame
    "r2qkb1r/1p2pppp/p1np1n2/6B1/3NP3/2N5/PPP2PPP/R2QKB1R w KQkq - 2 7",
    // 2. Ruy Lopez Chigorin positional tension
    "r1bq1rk1/2p1bppp/p1np1n2/1p2p3/4P3/1BP2N2/PP1P1PPP/RNBQR1K1 w - - 0 9",
    // 3. Tactical pin & sacrifice position
    "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1",
    // 4. Open king-side attack
    "r1b2rk1/2q2ppp/p2bpn2/1p1p4/3P4/1BN1PN2/PP2QPPP/R1B2RK1 b - - 1 12",
    // 5. Rook + minor piece tactical endgame
    "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
    // 6. Queen & Knight kingside assault
    "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10",
    // 7. Promotion & tactical race
    "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8"
};

static const int BENCH_DEPTHS[8] = { 4, 4, 4, 4, 4, 5, 4, 4 };

static search::Engine g_engine;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    chess::init_tables();
    g_engine.init();

    uint64_t record[128];
    int rec_len = 0;

    uint64_t total_nodes = 0;
    uint64_t total_qnodes = 0;

    for (int i = 0; i < 8; i++) {
        chess::Position pos;
        pos.set_fen(BENCH_FENS[i]);
        g_engine.clear_search_state();

        search::SearchResult res = g_engine.search_position(pos, BENCH_DEPTHS[i]);
        total_nodes += res.nodes;
        total_qnodes += res.qnodes;

        uint64_t pv_pack = 0;
        for (int k = 0; k < res.pv_len && k < 4; k++) {
            pv_pack |= (static_cast<uint64_t>(res.pv[k]) << (k * 16));
        }

        record[rec_len++] = (static_cast<uint64_t>(res.best_move) << 32) |
                            static_cast<uint32_t>(res.score);
        record[rec_len++] = pv_pack;
        record[rec_len++] = res.nodes ^ (res.qnodes << 17) ^ (res.tt_hits << 33);
        record[rec_len++] = res.beta_cutoffs ^ (static_cast<uint64_t>(res.pv_len) << 48);
    }

    // Fail-fast guard: ensure zero incremental vs fresh HalfKP accumulator discrepancies!
    if (g_engine.eval.stats.exact_checks_failed != 0) {
        return 0xDEAD5555ULL;
    }

    record[rec_len++] = total_nodes;
    record[rec_len++] = total_qnodes;
    record[rec_len++] = g_engine.eval.stats.eval_calls;
    record[rec_len++] = g_engine.eval.stats.incremental_updates;
    record[rec_len++] = g_engine.eval.stats.full_refreshes;
    record[rec_len++] = g_engine.eval.stats.exact_checks_passed;

    return XXH64(record, static_cast<size_t>(rec_len) * sizeof(uint64_t), 0x43484553534E4E55ULL);
}
