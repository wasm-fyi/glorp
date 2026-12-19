module main;

import goboard;
import ladder;
import core.simd;

@nogc nothrow:

__gshared GoBoard g_board;

pragma(inline, true)
int pt(int r, int c) {
    return r * BOARD_N + c;
}

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

/// Sets up a diagonal ladder starting near (15, 15) running toward (0, 0).
/// White stone at (15, 15) is chased by Black toward the top-left corner.
void setupDiagonalLadder(GoBoard* b, bool withBreaker) {
    resetBoard(b);
    // Classic L-shaped ladder mouth around White (15, 15) with atari at (14, 15).
    playMove(b, pt(15, 16), STONE_BLACK, false);
    playMove(b, pt(16, 15), STONE_BLACK, false);
    playMove(b, pt(16, 14), STONE_BLACK, false);
    playMove(b, pt(15, 15), STONE_WHITE, false);
    playMove(b, pt(14, 15), STONE_BLACK, false); // White (15,15) has 1 liberty at (15,14)
    if (withBreaker) {
        // Place White ladder-breaker stones along the diagonal path at (7, 7)
        playMove(b, pt(7, 7), STONE_WHITE, false);
        playMove(b, pt(7, 8), STONE_WHITE, false);
    }
}

/// Sets up a 1st-line edge ladder running from (0, 7) toward the corner (0, 0).
void setupEdgeLadder(GoBoard* b, bool withSupport) {
    resetBoard(b);
    playMove(b, pt(0, 7), STONE_WHITE, false);
    playMove(b, pt(0, 8), STONE_BLACK, false);
    playMove(b, pt(1, 7), STONE_BLACK, false); // White (0,7) has 1 liberty at (0,6)
    if (withSupport) {
        playMove(b, pt(1, 2), STONE_WHITE, false);
        playMove(b, pt(2, 2), STONE_WHITE, false);
    }
}

/// Plays a deterministic 140-move tactical self-play game with eye-avoidance,
/// capture priority, and DSU liberty tracking, then evaluates Tromp-Taylor score.
ulong runTacticalPlayout(GoBoard* b, ulong seed) {
    resetBoard(b);
    ulong rng = seed;
    ubyte turn = STONE_BLACK;
    int passes = 0;

    for (int ply = 0; ply < 140 && passes < 2; ++ply) {
        int bestSq = -1;
        int bestScore = -100000;
        ubyte enemy = (turn == STONE_BLACK) ? STONE_WHITE : STONE_BLACK;

        // Evaluate candidate empty intersections (deterministic strided subset + tactical neighbors).
        for (int sq = 0; sq < BOARD_CELLS; ++sq) {
            if (b.grid[sq] != STONE_EMPTY || sq == b.koSquare) continue;
            if (isEyeHeuristic(b, sq, turn)) continue; // Preserve own true eyes!

            int score = 0;
            int nc = g_nbrCount[sq];
            for (int i = 0; i < nc; ++i) {
                int nb = g_nbrs[sq][i];
                if (b.grid[nb] == enemy) {
                    int er = findRoot(b, nb);
                    int el = libCount(b.libs[er]);
                    if (el == 1) score += 240 * b.chainSize[er]; // Capture!
                    else if (el == 2) score += 45;               // Atari!
                } else if (b.grid[nb] == turn) {
                    int fr = findRoot(b, nb);
                    int fl = libCount(b.libs[fr]);
                    if (fl == 1) score += 160 * b.chainSize[fr]; // Save in atari!
                    else if (fl == 2) score += 25;
                }
            }

            // Center/star-point positional heuristic
            int r = sq / BOARD_N;
            int c = sq % BOARD_N;
            int dr = r - 9; if (dr < 0) dr = -dr;
            int dc = c - 9; if (dc < 0) dc = -dc;
            score += 24 - (dr + dc);

            // Deterministic tie-breaker jitter
            rng += 0x9E3779B97F4A7C15UL;
            ulong z = (rng ^ (rng >> 30)) * 0xBF58476D1CE4E5B9UL;
            score += cast(int)((z >> 59) & 15);

            if (score > bestScore) {
                MoveMark mk = saveMoveMark(b);
                if (playMove(b, sq, turn, true, true)) {
                    // Reject self-atari of single stone unless it captures.
                    int rr = findRoot(b, sq);
                    int nl = libCount(b.libs[rr]);
                    if (nl >= 2 || score >= 200) {
                        bestScore = score;
                        bestSq = sq;
                    }
                    rollbackMove(b, mk);
                } else {
                    rollbackMove(b, mk);
                }
            }
        }

        if (bestSq >= 0) {
            playMove(b, bestSq, turn, false, true);
            passes = 0;
        } else {
            passes++;
            b.koSquare = -1;
        }
        turn = (turn == STONE_BLACK) ? STONE_WHITE : STONE_BLACK;
    }

    TrompScore ts = computeTrompTaylorScore(b);
    ulong h = b.zhash;
    h = fnv1a64(h, cast(ulong)ts.blackArea);
    h = fnv1a64(h, cast(ulong)ts.whiteArea);
    h = fnv1a64(h, cast(ulong)ts.dame);
    h = fnv1a64(h, cast(ulong)ts.trueEyesBlack);
    h = fnv1a64(h, cast(ulong)ts.trueEyesWhite);
    h = fnv1a64(h, cast(ulong)b.blackCaptures);
    h = fnv1a64(h, cast(ulong)b.whiteCaptures);
    h = fnv1a64(h, cast(ulong)cast(long)ts.netScoreX2);
    return h;
}

extern(C) ulong benchmark() {
    ulong hash = 14695981039346656037UL;
    uint nodes = 0;

    // 1. Diagonal ladder WITHOUT breaker -> MUST be captured (true)
    setupDiagonalLadder(&g_board, false);
    bool cap1 = solveLadderCapture(&g_board, pt(15, 15), true, 0, 64, nodes);
    if (!cap1) return 0xDEAD0001UL;
    hash = fnv1a64(hash, cast(ulong)nodes);

    // 2. Diagonal ladder WITH breaker at (7,7)-(7,8) -> MUST escape (false)
    nodes = 0;
    setupDiagonalLadder(&g_board, true);
    bool cap2 = solveLadderCapture(&g_board, pt(15, 15), true, 0, 64, nodes);
    if (cap2) return 0xDEAD0002UL;
    hash = fnv1a64(hash, cast(ulong)nodes);

    // 3. Edge ladder WITHOUT support -> MUST be captured (true)
    nodes = 0;
    setupEdgeLadder(&g_board, false);
    bool cap3 = solveLadderCapture(&g_board, pt(0, 7), true, 0, 48, nodes);
    if (!cap3) return 0xDEAD0003UL;
    hash = fnv1a64(hash, cast(ulong)nodes);

    // 4. Edge ladder WITH support -> MUST escape (false)
    nodes = 0;
    setupEdgeLadder(&g_board, true);
    bool cap4 = solveLadderCapture(&g_board, pt(0, 7), true, 0, 48, nodes);
    if (cap4) return 0xDEAD0004UL;
    hash = fnv1a64(hash, cast(ulong)nodes);

    // 5. Run 3 deterministic 19x19 tactical games + Tromp-Taylor scoring
    immutable ulong[3] seeds = [
        0x6060202600000001UL,
        0x6060202600000002UL,
        0x6060202600000003UL,
    ];
    for (int i = 0; i < 3; ++i) {
        hash = fnv1a64(hash, runTacticalPlayout(&g_board, seeds[i]));
    }

    // Exercise SIMD128 over board stone counts per 4-cell chunk
    int4 acc = [0, 0, 0, 0];
    for (int sq = 0; sq + 4 <= BOARD_CELLS; sq += 4) {
        int4 v = void;
        v[0] = g_board.grid[sq];
        v[1] = g_board.grid[sq + 1];
        v[2] = g_board.grid[sq + 2];
        v[3] = g_board.grid[sq + 3];
        acc += v;
    }
    foreach (k; 0 .. 4) {
        hash = fnv1a64(hash, cast(ulong)acc[k]);
    }

    return hash;
}
