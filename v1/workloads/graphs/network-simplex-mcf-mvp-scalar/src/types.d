module types;

import core.simd;

@nogc nothrow:

enum int MAX_NODES = 1024;
enum int MAX_ARCS = 16384;
enum int MAX_TOTAL_ARCS = MAX_ARCS + MAX_NODES + 8;

enum int STATE_LOWER = 1;
enum int STATE_TREE = 0;
enum int STATE_UPPER = -1;

enum byte DIR_UP = 1;
enum byte DIR_DOWN = -1;

enum int ART_COST = 4_000_000;
enum int INF_CAP = 500_000_000;

enum PricingStrategy : int {
    BLOCK_SEARCH_SIMD = 0,
    CANDIDATE_LIST_SIMD = 1,
}

enum SolveStatus : int {
    OPTIMAL = 0,
    INFEASIBLE = 1,
    UNBOUNDED = 2,
    ITER_LIMIT = 3,
    VERIFY_FAILED = 4,
}

struct Rng {
@nogc nothrow:
    ulong s0;
    ulong s1;

    static ulong splitmix64(ref ulong x) {
        ulong z = (x += 0x9e3779b97f4a7c15UL);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
        return z ^ (z >> 31);
    }

    void seed(ulong val) {
        ulong x = val;
        s0 = splitmix64(x);
        s1 = splitmix64(x);
        if ((s0 | s1) == 0) s0 = 1;
    }

    ulong nextU64() {
        ulong x = s0;
        ulong y = s1;
        s0 = y;
        x ^= x << 23;
        s1 = x ^ y ^ (x >> 17) ^ (y >> 26);
        return s1 + y;
    }

    int nextRange(int lo, int hi) {
        if (hi <= lo) return lo;
        uint span = cast(uint)(hi - lo + 1);
        return lo + cast(int)(nextU64() % span);
    }
}

pragma(inline, true)
int4 makeInt4(int a, int b, int c, int d) {
    int4 v;
    v.array[0] = a;
    v.array[1] = b;
    v.array[2] = c;
    v.array[3] = d;
    return v;
}

pragma(inline, true)
int4 splatInt4(int x) {
    int4 v = x;
    return v;
}

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

struct SolveStats {
    SolveStatus status;
    long totalCost;
    long fixedCost;
    int pivots;
    int degeneratePivots;
    int flips;
    int pricingScans;
    int maxDepth;
    int totalFlowSum;
    ulong flowHash;
}

/// Complete Network Simplex workspace (statically allocated, reset per problem)
struct SimplexWorkspace {
@nogc nothrow:
    int numNodes;        // real nodes 0 .. numNodes - 1
    int numArcs;         // real arcs 0 .. numArcs - 1
    int artStart;        // 4-aligned start of artificial arcs
    int root;            // artificial root = numNodes
    int totalArcs;       // artStart + numNodes

    // Problem specification (original lower bounds stored for reconstruction/verification)
    int[MAX_NODES] origSupply;
    int[MAX_NODES] supply;

    // Arc arrays (padded to multiple of 4 for SIMD128 block pricing)
    align(16) int[MAX_TOTAL_ARCS] source;
    align(16) int[MAX_TOTAL_ARCS] target;
    align(16) int[MAX_TOTAL_ARCS] lower;
    align(16) int[MAX_TOTAL_ARCS] cap;      // upper - lower
    align(16) int[MAX_TOTAL_ARCS] cost;
    align(16) int[MAX_TOTAL_ARCS] flow;
    align(16) int[MAX_TOTAL_ARCS] state;    // +1 LOWER, 0 TREE, -1 UPPER

    // Threaded spanning-tree basis arrays (size numNodes + 1)
    int[MAX_NODES + 1] parent;
    int[MAX_NODES + 1] pred;
    byte[MAX_NODES + 1] predDir;
    int[MAX_NODES + 1] thread;
    int[MAX_NODES + 1] revThread;
    int[MAX_NODES + 1] succNum;
    int[MAX_NODES + 1] lastSucc;
    int[MAX_NODES + 1] depth;
    align(16) int[MAX_NODES + 1] pi;

    // Stem scratch buffers for threaded tree re-rooting
    int[MAX_NODES + 1] stemNodes;
    int[MAX_NODES + 1] stemTails;
    int[MAX_NODES + 1] stemOldSucc;
    int[MAX_NODES + 1] stemOldPred;
    byte[MAX_NODES + 1] stemOldDir;

    // Pricing state
    int nextArc;
    int blockSize;
    int candListSize;
    int candMinorLimit;
    int candCount;
    int candMinorCount;
    int[256] candList;

    // Verification scratch
    long[MAX_NODES] nodeBalance;

    long fixedCost;
    PricingStrategy strategy;

    void clear(int n) {
        numNodes = n;
        numArcs = 0;
        root = n;
        totalArcs = n;
        fixedCost = 0;
        nextArc = 0;
        candCount = 0;
        candMinorCount = 0;
        for (int i = 0; i < n; ++i) {
            origSupply[i] = 0;
            supply[i] = 0;
        }
    }

    int addArc(int u, int v, int lo, int hi, int c) {
        if (numArcs >= MAX_ARCS || u == v || hi < lo) return -1;
        int e = numArcs++;
        source[e] = u;
        target[e] = v;
        lower[e] = lo;
        cap[e] = hi - lo;
        cost[e] = c;
        flow[e] = 0;
        state[e] = STATE_LOWER;
        if (lo != 0) {
            supply[u] -= lo;
            supply[v] += lo;
            fixedCost += cast(long)lo * cast(long)c;
        }
        return e;
    }

    void setSupply(int u, int s) {
        origSupply[u] += s;
        supply[u] += s;
    }
}

__gshared SimplexWorkspace gWs;
