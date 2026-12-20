module main;

import bitboard;
import movegen;
import search;

@nogc nothrow:

extern (C) void* memset(void* dst, int c, size_t n) {
    ubyte* p = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) {
        p[i] = v;
    }
    return dst;
}

extern (C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

private ulong mix64(ulong h, ulong x) {
    h ^= x;
    h *= 0x100000001b3UL;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdUL;
    h ^= h >> 33;
    return h;
}

private uint sqMask(int sq) {
    return 1u << sq;
}

private bool verifyCaptureRules() {
    // 1. Triple jump test: Black man at sq 1 (row 0, col 3) jumps White men at 5 (1,2), 13 (3,2), 22 (5,4)
    //    Path: 1 -> 8 (via 5) -> 17 (via 13) -> 26 (via 22)
    Board b;
    b.black = sqMask(1);
    b.white = sqMask(5) | sqMask(13) | sqMask(22);
    b.kings = 0;
    b.stm = 0;

    MoveList list = void;
    generateMoves(b, list);
    if (!list.hasCapture || list.count != 1) return false;
    if (list.moves[0].numCaps != 3) return false;
    if (list.moves[0].toMask != sqMask(26)) return false;
    if (list.moves[0].capMask != (sqMask(5) | sqMask(13) | sqMask(22))) return false;

    // 2. King multi-jump must not jump the same piece twice in a diamond loop
    //    Black king at sq 13, white pieces around diamond: 9, 10, 17, 18 -> loop around 13->4->15->22->13 etc.
    Board loopB;
    loopB.black = sqMask(13);
    loopB.white = sqMask(9) | sqMask(18) | sqMask(17);
    loopB.kings = sqMask(13);
    loopB.stm = 0;
    generateMoves(loopB, list);
    if (!list.hasCapture || list.count == 0) return false;
    for (int i = 0; i < list.count; i++) {
        if (list.moves[i].numCaps > 3) return false;
    }
    return true;
}

private Board[6] buildEndgameSuite() {
    Board[6] suite;

    // 0: Classic First Position (White to move, 2 kings vs 2 kings + 1 man trap)
    suite[0] = Board(sqMask(14) | sqMask(19) | sqMask(27), sqMask(11) | sqMask(22), sqMask(14) | sqMask(19) | sqMask(11) | sqMask(22), 1);

    // 1: Midgame tactical 2-for-3 shot position (Black to move)
    suite[1] = Board(
        sqMask(4) | sqMask(5) | sqMask(8) | sqMask(9) | sqMask(12) | sqMask(14) | sqMask(15),
        sqMask(17) | sqMask(18) | sqMask(21) | sqMask(22) | sqMask(24) | sqMask(25) | sqMask(29),
        0u, 0
    );

    // 2: King promotion race + 3-vs-3 endgame (White to move)
    suite[2] = Board(
        sqMask(10) | sqMask(16) | sqMask(22),
        sqMask(11) | sqMask(17) | sqMask(26),
        sqMask(10) | sqMask(11), 1
    );

    // 3: Double-corner lock escape (Black to move, 3 kings vs 2 kings)
    suite[3] = Board(
        sqMask(3) | sqMask(6) | sqMask(14),
        sqMask(2) | sqMask(10),
        sqMask(3) | sqMask(6) | sqMask(14) | sqMask(2) | sqMask(10), 0
    );

    // 4: Back-rank bridge break (White to move)
    suite[4] = Board(
        sqMask(1) | sqMask(3) | sqMask(6) | sqMask(9) | sqMask(13) | sqMask(18),
        sqMask(14) | sqMask(21) | sqMask(22) | sqMask(25) | sqMask(28) | sqMask(30),
        sqMask(18), 1
    );

    // 5: Standard midgame 8-vs-8 unbalanced skirmish
    suite[5] = Board(
        sqMask(0) | sqMask(2) | sqMask(5) | sqMask(7) | sqMask(8) | sqMask(10) | sqMask(13) | sqMask(15),
        sqMask(17) | sqMask(19) | sqMask(20) | sqMask(22) | sqMask(24) | sqMask(26) | sqMask(29) | sqMask(31),
        0u, 0
    );

    return suite;
}

extern (C) ulong benchmark() {
    initZobrist();
    if (!verifyCaptureRules()) return 0xDEAD0001UL;

    Board[6] suite = buildEndgameSuite();
    ulong h = 0xCBF29CE484222325UL;

    for (int i = 0; i < 6; i++) {
        resetSearchTables();
        Board cur = suite[i];
        int maxD = (i == 0 || i == 2 || i == 3) ? 9 : 7;

        // Play 4 search plies from each position
        for (int ply = 0; ply < 4; ply++) {
            SearchResult res = iterativeDeepening(cur, maxD);
            h = mix64(h, res.bestMove.fromMask);
            h = mix64(h, res.bestMove.toMask);
            h = mix64(h, res.bestMove.capMask);
            h = mix64(h, cast(ulong)cast(long)res.score);
            h = mix64(h, res.nodes);

            if (res.bestMove.fromMask == 0) break;
            makeMove(cur, res.bestMove);
            h = mix64(h, hashBoard(cur));
        }
    }

    return h;
}
