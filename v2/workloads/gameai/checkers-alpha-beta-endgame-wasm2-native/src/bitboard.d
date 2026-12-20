module bitboard;

@nogc nothrow:

// 32-bit dark-square bitboard layout:
// Row 0 (Black home): bits  0..3  (cols 1,3,5,7)
// Row 1             : bits  4..7  (cols 0,2,4,6)
// ...
// Row 6             : bits 24..27 (cols 1,3,5,7)
// Row 7 (White home): bits 28..31 (cols 0,2,4,6)
//
// Black men move DOWN (toward row 7, higher bit indices).
// White men move UP   (toward row 0, lower bit indices).

enum uint EVEN_ROWS = 0x0F0F0F0Fu;
enum uint ODD_ROWS  = 0xF0F0F0F0u;
enum uint WHITE_CROWN_ROW = 0x0000000Fu; // Row 0
enum uint BLACK_CROWN_ROW = 0xF0000000u; // Row 7
enum uint CENTER_8 = 0x00666600u;
enum uint EDGE_SQUARES = 0x81818181u;

struct Board {
    uint black; // all black pieces (men + kings)
    uint white; // all white pieces (men + kings)
    uint kings; // subset of (black | white) that are kings
    ubyte stm;  // 0 = Black to move, 1 = White to move
}

pragma(inline, true) uint stepDL(uint b) {
    return ((b & 0x0F0F0F0Fu) << 4) | ((b & 0x00E0E0E0u) << 3);
}

pragma(inline, true) uint stepDR(uint b) {
    return ((b & 0x07070707u) << 5) | ((b & 0x00F0F0F0u) << 4);
}

pragma(inline, true) uint stepUL(uint b) {
    return ((b & 0x0F0F0F00u) >> 4) | ((b & 0xE0E0E0E0u) >> 5);
}

pragma(inline, true) uint stepUR(uint b) {
    return ((b & 0xF0F0F0F0u) >> 4) | ((b & 0x07070700u) >> 3);
}

pragma(inline, true) uint popcnt32(uint v) {
    v = v - ((v >> 1) & 0x55555555u);
    v = (v & 0x33333333u) + ((v >> 2) & 0x33333333u);
    return (((v + (v >> 4)) & 0x0F0F0F0Fu) * 0x01010101u) >> 24;
}

pragma(inline, true) uint ctz32(uint v) {
    static immutable ubyte[32] debruijn = [
        0, 1, 28, 2, 29, 14, 24, 3, 30, 22, 20, 15, 25, 17, 4, 8,
        31, 27, 13, 23, 21, 19, 16, 7, 26, 12, 18, 6, 11, 5, 10, 9
    ];
    uint lsb = v & (0u - v);
    return debruijn[(lsb * 0x077CB531u) >> 27];
}

// Advancement bonus for Black men (row 0 -> row 7)
static immutable short[32] BLACK_ADV_PST = [
    12, 12, 12, 12,
     4,  6,  6,  4,
     6, 10, 10,  6,
    10, 16, 16, 10,
    16, 22, 22, 16,
    24, 30, 30, 24,
    36, 40, 40, 36,
     0,  0,  0,  0
];

// Advancement bonus for White men (row 7 -> row 0)
static immutable short[32] WHITE_ADV_PST = [
     0,  0,  0,  0,
    36, 40, 40, 36,
    24, 30, 30, 24,
    16, 22, 22, 16,
    10, 16, 16, 10,
     6, 10, 10,  6,
     4,  6,  6,  4,
    12, 12, 12, 12
];

// King centralization / edge-avoidance table
static immutable short[32] KING_PST = [
    -6, -2, -2, -8,
    -2,  6,  8, -4,
    -4, 10, 12, -2,
    -2, 14, 16, -4,
    -4, 16, 14, -2,
    -2, 12, 10, -4,
    -4,  8,  6, -2,
    -8, -2, -2, -6
];

// Deterministic Zobrist keys for (32 squares * 4 piece types) + stm
__gshared ulong[129] g_zobrist;

void initZobrist() {
    ulong s = 0x243F6A8885A308D3UL;
    for (int i = 0; i < 129; i++) {
        s += 0x9E3779B97F4A7C15UL;
        ulong z = s;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
        g_zobrist[i] = z ^ (z >> 31);
    }
}

ulong hashBoard(ref const Board b) {
    ulong h = b.stm ? g_zobrist[128] : 0UL;
    uint bm = b.black & ~b.kings;
    uint bk = b.black & b.kings;
    uint wm = b.white & ~b.kings;
    uint wk = b.white & b.kings;

    while (bm) { uint sq = ctz32(bm); h ^= g_zobrist[sq]; bm &= bm - 1; }
    while (bk) { uint sq = ctz32(bk); h ^= g_zobrist[32 + sq]; bk &= bk - 1; }
    while (wm) { uint sq = ctz32(wm); h ^= g_zobrist[64 + sq]; wm &= wm - 1; }
    while (wk) { uint sq = ctz32(wk); h ^= g_zobrist[96 + sq]; wk &= wk - 1; }
    return h;
}

int evaluate(ref const Board b) {
    uint bm = b.black & ~b.kings;
    uint bk = b.black & b.kings;
    uint wm = b.white & ~b.kings;
    uint wk = b.white & b.kings;

    int bMat = cast(int)popcnt32(bm) * 100 + cast(int)popcnt32(bk) * 185;
    int wMat = cast(int)popcnt32(wm) * 100 + cast(int)popcnt32(wk) * 185;

    // Slight trade-down bonus when ahead in material
    int diff = bMat - wMat;
    int tot = bMat + wMat;
    int score = diff;
    if (diff > 0 && tot > 0) {
        score += (diff * (2400 - tot)) / 2400;
    } else if (diff < 0 && tot > 0) {
        score += (diff * (2400 - tot)) / 2400;
    }

    uint m = bm;
    while (m) { uint sq = ctz32(m); score += BLACK_ADV_PST[sq]; m &= m - 1; }
    m = wm;
    while (m) { uint sq = ctz32(m); score -= WHITE_ADV_PST[sq]; m &= m - 1; }
    m = bk;
    while (m) { uint sq = ctz32(m); score += KING_PST[sq]; m &= m - 1; }
    m = wk;
    while (m) { uint sq = ctz32(m); score -= KING_PST[sq]; m &= m - 1; }

    // Center control & back-rank guard
    score += cast(int)popcnt32(b.black & CENTER_8) * 5;
    score -= cast(int)popcnt32(b.white & CENTER_8) * 5;
    if ((bm & 0x0000000Fu) == 0x0000000Fu) score += 10;
    if ((wm & 0xF0000000u) == 0xF0000000u) score -= 10;

    // Mobility estimate (empty squares adjacent to side pieces)
    uint empty = ~(b.black | b.white);
    uint bMob = (stepDL(b.black) | stepDR(b.black) | stepUL(bk) | stepUR(bk)) & empty;
    uint wMob = (stepUL(b.white) | stepUR(b.white) | stepDL(wk) | stepDR(wk)) & empty;
    score += cast(int)popcnt32(bMob) * 3;
    score -= cast(int)popcnt32(wMob) * 3;

    // Tempo bonus
    score += (b.stm == 0) ? 4 : -4;
    return (b.stm == 0) ? score : -score;
}
