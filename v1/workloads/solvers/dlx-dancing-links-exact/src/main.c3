module main;

import dlx;
import puzzles;

DlxSolver g_dlx;

fn ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong digest = 14695981039346656037;

    // 1. N-Queens exact cover (N=8 -> 92, N=10 -> 724, N=11 -> 2680)
    {
        uint[3] ns = { 8, 10, 11 };
        ulong[3] expected = { 92, 724, 2680 };
        for (uint i = 0; i < 3; i++) {
            puzzles::build_nqueens(&g_dlx, ns[i]);
            dlx::search(&g_dlx, 0, 0);
            if (g_dlx.solutions != expected[i]) return 0xDEAD0001 + (ulong)i;
            digest = fnv_mix(digest, g_dlx.solutions);
            digest = fnv_mix(digest, g_dlx.updates);
            digest = fnv_mix(digest, g_dlx.sol_hash);
        }
    }

    // 2. Pentomino tilings with exact D2 / D4 symmetry breaking
    // 6x10 -> 2339, 5x12 -> 1010, 4x15 -> 368, 8x8 with 2x2 center hole -> 65
    {
        puzzles::build_pentomino_board(&g_dlx, 6, 10, false, 1);
        dlx::search(&g_dlx, 0, 0);
        if (g_dlx.solutions != 2339) return 0xDEAD1001;
        digest = fnv_mix(digest, g_dlx.solutions);
        digest = fnv_mix(digest, g_dlx.updates);
        digest = fnv_mix(digest, g_dlx.sol_hash);

        puzzles::build_pentomino_board(&g_dlx, 5, 12, false, 1);
        dlx::search(&g_dlx, 0, 0);
        if (g_dlx.solutions != 1010) return 0xDEAD1002;
        digest = fnv_mix(digest, g_dlx.solutions);
        digest = fnv_mix(digest, g_dlx.updates);
        digest = fnv_mix(digest, g_dlx.sol_hash);

        puzzles::build_pentomino_board(&g_dlx, 4, 15, false, 1);
        dlx::search(&g_dlx, 0, 0);
        if (g_dlx.solutions != 368) return 0xDEAD1003;
        digest = fnv_mix(digest, g_dlx.solutions);
        digest = fnv_mix(digest, g_dlx.updates);
        digest = fnv_mix(digest, g_dlx.sol_hash);

        puzzles::build_pentomino_board(&g_dlx, 8, 8, true, 2);
        dlx::search(&g_dlx, 0, 0);
        if (g_dlx.solutions != 65) return 0xDEAD1004;
        digest = fnv_mix(digest, g_dlx.solutions);
        digest = fnv_mix(digest, g_dlx.updates);
        digest = fnv_mix(digest, g_dlx.sol_hash);
    }

    // 3. Hard 9x9 Sudokus (AI Escargot + Arto Inkala 2012)
    {
        char* p1 = "1....7.9..3..2...8..96..5....53..9...1..8...26....4...3......1..4......7..7...3..";
        puzzles::build_sudoku(&g_dlx, p1);
        dlx::search(&g_dlx, 0, 0);
        if (g_dlx.solutions != 1) return 0xDEAD2001;
        digest = fnv_mix(digest, g_dlx.updates);
        digest = fnv_mix(digest, g_dlx.sol_hash);

        char* p2 = "8..........36......7..9.2...5...7.......457.....1...3...1....68..85...1..9....4..";
        puzzles::build_sudoku(&g_dlx, p2);
        dlx::search(&g_dlx, 0, 0);
        if (g_dlx.solutions != 1) return 0xDEAD2002;
        digest = fnv_mix(digest, g_dlx.updates);
        digest = fnv_mix(digest, g_dlx.sol_hash);
    }

    return digest;
}
