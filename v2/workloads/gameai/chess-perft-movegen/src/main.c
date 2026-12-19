#include "chess.h"
#include "glorp_shim.h"
#include "xxhash.h"

typedef struct {
    const char *fen;
    int depth;
    uint64_t expected_nodes;
} PerftCase;

static const PerftCase PERFT_SUITE[6] = {
    // 1. Initial position
    { "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", 3, 8902ULL },
    // 2. Kiwipete (castling + promotions + pins)
    { "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 3, 97862ULL },
    // 3. En-passant horizontal pin & promotion edge cases
    { "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 4, 43238ULL },
    // 4. Promotions + castling rights invalidation
    { "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 3, 9467ULL },
    // 5. Edwards position (discovered check, promotion check)
    { "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 3, 62379ULL },
    // 6. Symmetric midgame
    { "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10", 3, 89890ULL },
};

static uint64_t g_leaf_xor = 0;

static uint64_t perft(ChessBoard *b, int depth) {
    MoveList list;
    int n = chess_gen_legal(b, &list);
    if (depth == 1) {
        if (n > 0) {
            g_leaf_xor ^= chess_simd_board_sig(b) ^ (uint64_t)list.moves[0];
        }
        return (uint64_t)n;
    }
    uint64_t nodes = 0;
    UndoInfo u;
    for (int i = 0; i < n; i++) {
        chess_make_move(b, list.moves[i], &u);
        nodes += perft(b, depth - 1);
        chess_unmake_move(b, &u);
    }
    return nodes;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    chess_init_tables();
    g_leaf_xor = 0x5045524654323032ULL;

    uint64_t results[8];
    ChessBoard board;

    for (int i = 0; i < 6; i++) {
        if (!chess_parse_fen(&board, PERFT_SUITE[i].fen)) {
            return 0xDEAD0000ULL | (uint64_t)i;
        }
        uint64_t count = perft(&board, PERFT_SUITE[i].depth);
        if (count != PERFT_SUITE[i].expected_nodes) {
            // Encode exact mismatch diagnostics
            return 0xDEAD1000ULL | ((uint64_t)i << 24) | (count & 0xFFFFFFULL);
        }
        results[i] = count;
    }

    // Also run Perft(4) on Position 1 (197,281 nodes)
    chess_parse_fen(&board, PERFT_SUITE[0].fen);
    uint64_t p1_d4 = perft(&board, 4);
    if (p1_d4 != 197281ULL) {
        return 0xDEAD2000ULL | (p1_d4 & 0xFFFFFFULL);
    }
    results[6] = p1_d4;
    results[7] = g_leaf_xor;

    return XXH64(results, sizeof(results), 0x5045524654ULL);
}
