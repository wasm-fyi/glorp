module goboard;

import core.simd;

@nogc nothrow:

enum int BOARD_N = 19;
enum int BOARD_CELLS = BOARD_N * BOARD_N; // 361
enum int LIB_WORDS = 6;                 // 6 * 64 = 384 >= 361

enum ubyte STONE_EMPTY = 0;
enum ubyte STONE_BLACK = 1;
enum ubyte STONE_WHITE = 2;

struct LibMask {
    ulong[LIB_WORDS] w;
}

pragma(inline, true)
int popcnt64(ulong x) {
    x = x - ((x >> 1) & 0x5555555555555555UL);
    x = (x & 0x3333333333333333UL) + ((x >> 2) & 0x3333333333333333UL);
    x = (x + (x >> 4)) & 0x0F0F0F0F0F0F0F0FUL;
    return cast(int)((x * 0x0101010101010101UL) >> 56);
}

pragma(inline, true)
int ctz64(ulong x) {
    int n = 0;
    if ((x & 0xFFFFFFFFUL) == 0) { n += 32; x >>= 32; }
    if ((x & 0xFFFFUL) == 0) { n += 16; x >>= 16; }
    if ((x & 0xFFUL) == 0) { n += 8; x >>= 8; }
    if ((x & 0xFUL) == 0) { n += 4; x >>= 4; }
    if ((x & 0x3UL) == 0) { n += 2; x >>= 2; }
    if ((x & 0x1UL) == 0) { n += 1; }
    return n;
}

pragma(inline, true)
int libCount(const ref LibMask m) {
    int c = 0;
    foreach (k; 0 .. LIB_WORDS) {
        if (m.w[k] != 0) c += popcnt64(m.w[k]);
    }
    return c;
}

int extractLibs(const ref LibMask m, int* outSq, int maxOut) {
    int n = 0;
    foreach (k; 0 .. LIB_WORDS) {
        ulong word = m.w[k];
        while (word != 0 && n < maxOut) {
            int b = ctz64(word);
            outSq[n++] = k * 64 + b;
            word &= word - 1;
        }
    }
    return n;
}

enum ubyte UNDO_BOARD  = 1;
enum ubyte UNDO_PARENT = 2;
enum ubyte UNDO_SIZE   = 3;
enum ubyte UNDO_NEXT   = 4;
enum ubyte UNDO_LIB    = 5;

struct UndoEntry {
    ubyte kind;
    ushort idx;
    ushort wordIdx;
    ulong oldVal;
}

enum int MAX_UNDO = 8192;

struct GoBoard {
    ubyte[BOARD_CELLS] grid;
    ushort[BOARD_CELLS] parent;
    ushort[BOARD_CELLS] chainSize;
    ushort[BOARD_CELLS] chainNext;
    LibMask[BOARD_CELLS] libs;

    ulong[3][BOARD_CELLS] zobrist;
    ulong zhash;
    int koSquare;
    uint blackCaptures;
    uint whiteCaptures;

    UndoEntry[MAX_UNDO] undoStack;
    int undoTop;
}

__gshared short[4][BOARD_CELLS] g_nbrs;
__gshared ubyte[BOARD_CELLS] g_nbrCount;
__gshared short[4][BOARD_CELLS] g_diags;
__gshared ubyte[BOARD_CELLS] g_diagCount;
__gshared bool g_tablesInit = false;

void initTopology() {
    if (g_tablesInit) return;
    immutable int[4] dr = [-1, 1, 0, 0];
    immutable int[4] dc = [0, 0, -1, 1];
    immutable int[4] ddr = [-1, -1, 1, 1];
    immutable int[4] ddc = [-1, 1, -1, 1];

    for (int r = 0; r < BOARD_N; ++r) {
        for (int c = 0; c < BOARD_N; ++c) {
            int sq = r * BOARD_N + c;
            ubyte cnt = 0;
            for (int k = 0; k < 4; ++k) {
                int nr = r + dr[k];
                int nc = c + dc[k];
                if (nr >= 0 && nr < BOARD_N && nc >= 0 && nc < BOARD_N) {
                    g_nbrs[sq][cnt++] = cast(short)(nr * BOARD_N + nc);
                }
            }
            g_nbrCount[sq] = cnt;

            ubyte dcnt = 0;
            for (int k = 0; k < 4; ++k) {
                int nr = r + ddr[k];
                int nc = c + ddc[k];
                if (nr >= 0 && nr < BOARD_N && nc >= 0 && nc < BOARD_N) {
                    g_diags[sq][dcnt++] = cast(short)(nr * BOARD_N + nc);
                }
            }
            g_diagCount[sq] = dcnt;
        }
    }
    g_tablesInit = true;
}

void resetBoard(GoBoard* b) {
    initTopology();
    for (int i = 0; i < BOARD_CELLS; ++i) {
        b.grid[i] = STONE_EMPTY;
        b.parent[i] = cast(ushort)i;
        b.chainSize[i] = 0;
        b.chainNext[i] = cast(ushort)i;
        foreach (k; 0 .. LIB_WORDS) b.libs[i].w[k] = 0;
    }
    ulong rng = 0x5EED90B0A4D00001UL;
    for (int sq = 0; sq < BOARD_CELLS; ++sq) {
        for (int col = 0; col < 3; ++col) {
            rng += 0x9E3779B97F4A7C15UL;
            ulong z = rng;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            b.zobrist[sq][col] = z ^ (z >> 31);
        }
    }
    b.zhash = 0;
    b.koSquare = -1;
    b.blackCaptures = 0;
    b.whiteCaptures = 0;
    b.undoTop = 0;
}

pragma(inline, true)
int findRoot(const GoBoard* b, int x) {
    while (b.parent[x] != x) {
        x = b.parent[x];
    }
    return x;
}

pragma(inline, true)
void pushUndo(GoBoard* b, ubyte kind, ushort idx, ushort wordIdx, ulong oldVal) {
    if (b.undoTop < MAX_UNDO) {
        b.undoStack[b.undoTop++] = UndoEntry(kind, idx, wordIdx, oldVal);
    }
}

pragma(inline, true)
void setBoardCell(GoBoard* b, int sq, ubyte val, bool record) {
    if (record) pushUndo(b, UNDO_BOARD, cast(ushort)sq, 0, b.grid[sq]);
    b.zhash ^= b.zobrist[sq][b.grid[sq]];
    b.grid[sq] = val;
    b.zhash ^= b.zobrist[sq][val];
}

pragma(inline, true)
void setParent(GoBoard* b, int sq, ushort val, bool record) {
    if (record) pushUndo(b, UNDO_PARENT, cast(ushort)sq, 0, b.parent[sq]);
    b.parent[sq] = val;
}

pragma(inline, true)
void setChainSize(GoBoard* b, int sq, ushort val, bool record) {
    if (record) pushUndo(b, UNDO_SIZE, cast(ushort)sq, 0, b.chainSize[sq]);
    b.chainSize[sq] = val;
}

pragma(inline, true)
void setChainNext(GoBoard* b, int sq, ushort val, bool record) {
    if (record) pushUndo(b, UNDO_NEXT, cast(ushort)sq, 0, b.chainNext[sq]);
    b.chainNext[sq] = val;
}

pragma(inline, true)
void setLibWord(GoBoard* b, int root, int k, ulong val, bool record) {
    if (b.libs[root].w[k] == val) return;
    if (record) pushUndo(b, UNDO_LIB, cast(ushort)root, cast(ushort)k, b.libs[root].w[k]);
    b.libs[root].w[k] = val;
}

pragma(inline, true)
void addLibBit(GoBoard* b, int root, int sq, bool record) {
    int k = sq >> 6;
    ulong bit = 1UL << (sq & 63);
    ulong cur = b.libs[root].w[k];
    if ((cur & bit) == 0) {
        setLibWord(b, root, k, cur | bit, record);
    }
}

pragma(inline, true)
void clearLibBit(GoBoard* b, int root, int sq, bool record) {
    int k = sq >> 6;
    ulong bit = 1UL << (sq & 63);
    ulong cur = b.libs[root].w[k];
    if ((cur & bit) != 0) {
        setLibWord(b, root, k, cur & ~bit, record);
    }
}

struct MoveMark {
    int undoMark;
    ulong prevHash;
    int prevKo;
    uint prevBCap;
    uint prevWCap;
}

MoveMark saveMoveMark(const GoBoard* b) {
    return MoveMark(b.undoTop, b.zhash, b.koSquare, b.blackCaptures, b.whiteCaptures);
}

void rollbackMove(GoBoard* b, MoveMark mark) {
    while (b.undoTop > mark.undoMark) {
        UndoEntry e = b.undoStack[--b.undoTop];
        if (e.kind == UNDO_BOARD) b.grid[e.idx] = cast(ubyte)e.oldVal;
        else if (e.kind == UNDO_PARENT) b.parent[e.idx] = cast(ushort)e.oldVal;
        else if (e.kind == UNDO_SIZE) b.chainSize[e.idx] = cast(ushort)e.oldVal;
        else if (e.kind == UNDO_NEXT) b.chainNext[e.idx] = cast(ushort)e.oldVal;
        else if (e.kind == UNDO_LIB) b.libs[e.idx].w[e.wordIdx] = e.oldVal;
    }
    b.zhash = mark.prevHash;
    b.koSquare = mark.prevKo;
    b.blackCaptures = mark.prevBCap;
    b.whiteCaptures = mark.prevWCap;
}

int mergeChains(GoBoard* b, int r1, int r2, bool record) {
    if (r1 == r2) return r1;
    if (b.chainSize[r1] < b.chainSize[r2]) {
        int tmp = r1; r1 = r2; r2 = tmp;
    }
    // Union liberty masks using 128-bit SIMD288 ulong2 vectors (3 pairs = 6 words).
    for (int pair = 0; pair < 3; ++pair) {
        int k0 = pair * 2;
        ulong2 a = void;
        a[0] = b.libs[r1].w[k0];
        a[1] = b.libs[r1].w[k0 + 1];
        ulong2 c = void;
        c[0] = b.libs[r2].w[k0];
        c[1] = b.libs[r2].w[k0 + 1];
        ulong2 merged = a | c;
        setLibWord(b, r1, k0, merged[0], record);
        setLibWord(b, r1, k0 + 1, merged[1], record);
    }

    // Splice circular stone lists: r1 <-> r2
    ushort n1 = b.chainNext[r1];
    ushort n2 = b.chainNext[r2];
    setChainNext(b, r1, n2, record);
    setChainNext(b, r2, n1, record);
    setParent(b, r2, cast(ushort)r1, record);
    setChainSize(b, r1, cast(ushort)(b.chainSize[r1] + b.chainSize[r2]), record);
    return r1;
}

int removeChain(GoBoard* b, int root, ubyte enemyColor, bool record, out int singleCapturedSq) {
    int removed = 0;
    singleCapturedSq = -1;
    int cur = root;
    ubyte friendlyColor = b.grid[root];
    do {
        int next = b.chainNext[cur];
        if (removed == 0) singleCapturedSq = cur;
        else singleCapturedSq = -1;

        setBoardCell(b, cur, STONE_EMPTY, record);
        setParent(b, cur, cast(ushort)cur, record);
        setChainSize(b, cur, 0, record);

        // Add cur as a liberty to any adjacent enemy chain.
        int nc = g_nbrCount[cur];
        for (int i = 0; i < nc; ++i) {
            int nb = g_nbrs[cur][i];
            if (b.grid[nb] == enemyColor) {
                int er = findRoot(b, nb);
                addLibBit(b, er, cur, record);
            }
        }
        removed++;
        cur = next;
    } while (cur != root);

    // Clear chainNext links on old root? Not needed since chainSize==0 & grid==EMPTY.
    if (friendlyColor == STONE_WHITE) b.blackCaptures += cast(uint)removed;
    else b.whiteCaptures += cast(uint)removed;
    return removed;
}

/// Attempts to play stone of `color` at `sq`. Returns true if legal, updating DSU & liberties.
bool playMove(GoBoard* b, int sq, ubyte color, bool record, bool checkKo = true) {
    if (sq < 0 || sq >= BOARD_CELLS || b.grid[sq] != STONE_EMPTY) return false;
    if (checkKo && sq == b.koSquare) return false;

    MoveMark mark = saveMoveMark(b);
    ubyte enemy = (color == STONE_BLACK) ? STONE_WHITE : STONE_BLACK;

    setBoardCell(b, sq, color, record);
    setParent(b, sq, cast(ushort)sq, record);
    setChainSize(b, sq, 1, record);
    setChainNext(b, sq, cast(ushort)sq, record);
    foreach (k; 0 .. LIB_WORDS) setLibWord(b, sq, k, 0, record);

    int root = sq;
    int totalCaptured = 0;
    int lastSingleCapSq = -1;

    // Step 1: Collect empty neighbor liberties and remove `sq` from neighbor liberty sets.
    int nc = g_nbrCount[sq];
    for (int i = 0; i < nc; ++i) {
        int nb = g_nbrs[sq][i];
        ubyte c = b.grid[nb];
        if (c == STONE_EMPTY) {
            addLibBit(b, root, nb, record);
        } else {
            int nr = findRoot(b, nb);
            clearLibBit(b, nr, sq, record);
            if (c == enemy) {
                if (libCount(b.libs[nr]) == 0) {
                    int singleCap = -1;
                    totalCaptured += removeChain(b, nr, color, record, singleCap);
                    if (totalCaptured == 1) lastSingleCapSq = singleCap;
                    else lastSingleCapSq = -1;
                }
            }
        }
    }

    // Step 2: Merge with adjacent friendly chains.
    for (int i = 0; i < nc; ++i) {
        int nb = g_nbrs[sq][i];
        if (b.grid[nb] == color) {
            int nr = findRoot(b, nb);
            root = mergeChains(b, root, nr, record);
        }
    }

    // Step 3: Suicide check — illegal if resulting group has 0 liberties.
    if (libCount(b.libs[root]) == 0) {
        rollbackMove(b, mark);
        return false;
    }

    // Step 4: Update simple Ko square (single stone captured by a single stone with 1 liberty).
    if (totalCaptured == 1 && b.chainSize[root] == 1 && libCount(b.libs[root]) == 1) {
        b.koSquare = lastSingleCapSq;
    } else {
        b.koSquare = -1;
    }
    return true;
}
