module types;

// Core geometry and solver limits
enum int MAX_W = 16;
enum int MAX_H = 16;
enum int MAX_CELLS = 128;
enum int MAX_BOXES = 8;
enum int MAX_DEPTH = 128;
enum int INF_DIST = 10000;

// Directions: 0=North, 1=South, 2=West, 3=East
enum ubyte DIR_N = 0;
enum ubyte DIR_S = 1;
enum ubyte DIR_W = 2;
enum ubyte DIR_E = 3;

immutable ubyte[4] OPP_DIR = [DIR_S, DIR_N, DIR_E, DIR_W];
immutable int[4] DR = [-1, 1, 0, 0];
immutable int[4] DC = [0, 0, -1, 1];

// Native Wasm 2.0 SIMD128 vector types
alias Vec2u64 = __vector(ulong[2]);
alias Vec4i32 = __vector(int[4]);

// 128-bit cell bitset backed directly by a Wasm v128 vector
struct Bitset128 {
    Vec2u64 v;

    static Bitset128 zero() @nogc nothrow pure {
        Bitset128 b;
        b.v = [0UL, 0UL];
        return b;
    }

    static Bitset128 fromBit(int cell) @nogc nothrow pure {
        Bitset128 b;
        b.v = [0UL, 0UL];
        if (cell < 64) {
            b.v[0] = 1UL << cell;
        } else {
            b.v[1] = 1UL << (cell - 64);
        }
        return b;
    }

    pragma(inline, true)
    void set(int cell) @nogc nothrow pure {
        if (cell < 64) {
            v[0] |= (1UL << cell);
        } else {
            v[1] |= (1UL << (cell - 64));
        }
    }

    pragma(inline, true)
    void clear(int cell) @nogc nothrow pure {
        if (cell < 64) {
            v[0] &= ~(1UL << cell);
        } else {
            v[1] &= ~(1UL << (cell - 64));
        }
    }

    pragma(inline, true)
    bool test(int cell) const @nogc nothrow pure {
        if (cell < 64) {
            return ((v[0] >> cell) & 1UL) != 0;
        }
        return ((v[1] >> (cell - 64)) & 1UL) != 0;
    }

    pragma(inline, true)
    bool empty() const @nogc nothrow pure {
        return (v[0] | v[1]) == 0UL;
    }

    pragma(inline, true)
    bool equals(const ref Bitset128 other) const @nogc nothrow pure {
        Vec2u64 diff = v ^ other.v;
        return (diff[0] | diff[1]) == 0UL;
    }

    pragma(inline, true)
    Bitset128 bitOr(const ref Bitset128 other) const @nogc nothrow pure {
        Bitset128 r;
        r.v = v | other.v;
        return r;
    }

    pragma(inline, true)
    Bitset128 bitAnd(const ref Bitset128 other) const @nogc nothrow pure {
        Bitset128 r;
        r.v = v & other.v;
        return r;
    }

    pragma(inline, true)
    Bitset128 bitAndNot(const ref Bitset128 other) const @nogc nothrow pure {
        Bitset128 r;
        r.v = v & (~other.v);
        return r;
    }

    pragma(inline, true)
    bool intersects(const ref Bitset128 other) const @nogc nothrow pure {
        Vec2u64 a = v & other.v;
        return (a[0] | a[1]) != 0UL;
    }

    pragma(inline, true)
    bool isSubsetOf(const ref Bitset128 other) const @nogc nothrow pure {
        Vec2u64 diff = v & (~other.v);
        return (diff[0] | diff[1]) == 0UL;
    }
}

pragma(inline, true)
int ctz64(ulong x) @nogc nothrow pure {
    int n = 0;
    if ((x & 0xFFFFFFFFUL) == 0) { n += 32; x >>= 32; }
    if ((x & 0xFFFFUL) == 0)     { n += 16; x >>= 16; }
    if ((x & 0xFFUL) == 0)       { n += 8;  x >>= 8;  }
    if ((x & 0xFUL) == 0)        { n += 4;  x >>= 4;  }
    if ((x & 0x3UL) == 0)        { n += 2;  x >>= 2;  }
    if ((x & 0x1UL) == 0)        { n += 1; }
    return n;
}

pragma(inline, true)
int firstSetBit(const ref Bitset128 b) @nogc nothrow pure {
    if (b.v[0] != 0UL) return ctz64(b.v[0]);
    if (b.v[1] != 0UL) return 64 + ctz64(b.v[1]);
    return -1;
}

pragma(inline, true)
ulong splitmix64(ref ulong state) @nogc nothrow pure {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

pragma(inline, true)
ulong mix64(ulong h, ulong v) @nogc nothrow pure {
    h ^= v;
    h *= 0x9e3779b97f4a7c15UL;
    h ^= h >> 30;
    h *= 0xbf58476d1ce4e5b9UL;
    h ^= h >> 27;
    return h;
}

struct Level {
    int id;
    int width;
    int height;
    int numCells;
    int numBoxes;
    int initPlayer;

    // Compact cell <-> grid coordinates
    ubyte[MAX_CELLS] cellRow;
    ubyte[MAX_CELLS] cellCol;
    short[MAX_H][MAX_W] gridToCell;

    // Adjacency in 4 directions (-1 if wall)
    short[4][MAX_CELLS] adj;

    // Initial box positions and goal cells
    ubyte[MAX_BOXES] initBoxes;
    ubyte[MAX_BOXES] goalCells;

    // Precomputed masks (v128 Bitsets)
    Bitset128 allMask;
    Bitset128 goalMask;
    Bitset128 deadMask;
    Bitset128[4] tunnelMask; // tunnelMask[dir]: cells where pushing in dir enters a 1-wide tunnel

    // Exact single-box minimum push distance from cell c to goal g
    short[MAX_BOXES][MAX_CELLS] distMatrix;

    // Zobrist hash keys
    ulong[MAX_CELLS] zobristBox;
    ulong[MAX_CELLS] zobristPlayer;
}

struct PushMove {
    ubyte boxIdx;
    ubyte dir;
    ubyte steps;     // >= 1 (macro steps through tunnel)
    ubyte startCell;
    ubyte endCell;
    short orderKey;
}

struct SolveStats {
    ulong nodes;
    ulong ttHits;
    ulong deadSimple;
    ulong deadFreeze;
    ulong deadCorral;
    ulong deadHungarian;
    ulong tunnelMacros;
    ulong corralPrunes;
    int optimalPushes;
    int solutionSteps;
    ulong solutionHash;
    bool solved;
    bool verified;
}
