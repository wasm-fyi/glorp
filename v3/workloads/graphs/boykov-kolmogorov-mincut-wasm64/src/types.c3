module types;

const int MAX_GRID_W = 64;
const int MAX_GRID_H = 64;
const int MAX_NODES = MAX_GRID_W * MAX_GRID_H;      // 4096
const int MAX_HALFEDGES = MAX_NODES * 8;             // 32768 (covers 4-connected & 8-connected)
const int ACTIVE_Q_CAP = MAX_NODES * 4;              // 16384
const int ACTIVE_Q_MASK = ACTIVE_Q_CAP - 1;
const int ORPHAN_Q_CAP = MAX_NODES * 2;              // 8192

const char TREE_FREE = 0;
const char TREE_S = 1;
const char TREE_T = 2;

const int PARENT_NONE = -3;
const int PARENT_ORPHAN = -2;
const int PARENT_TERMINAL = -1;

const int INF_CAP = 10000000;
const ulong FNV_OFFSET = 14695981039346656037UL;

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

fn ulong fnv1a_mix(ulong h, ulong v) @inline {
    ulong acc = h;
    for (int s = 0; s < 64; s += 8) {
        acc ^= (v >> s) & 0xFFUL;
        acc *= 1099511628211UL;
    }
    return acc;
}

struct HalfEdge {
    int to;
    int next;
    int rcap;
    int orig_cap;
}

struct BKGraph {
    int num_nodes;
    int num_edges; // always even; pair is (e, e^1)

    int[MAX_NODES] head;
    HalfEdge[MAX_HALFEDGES] edges;

    // Terminal capacities collapsed per node:
    // tr_cap > 0 => S -> v residual capacity
    // tr_cap < 0 => v -> T residual capacity
    int[MAX_NODES] tr_cap;
    int[MAX_NODES] orig_cap_s;
    int[MAX_NODES] orig_cap_t;

    // BK algorithm state
    char[MAX_NODES] tree;
    int[MAX_NODES] parent_edge; // index in edges[], or PARENT_TERMINAL / PARENT_ORPHAN / PARENT_NONE
    int[MAX_NODES] dist;
    int[MAX_NODES] timestamp;
    bool[MAX_NODES] in_active;

    int[ACTIVE_Q_CAP] active_q;
    int active_head;
    int active_tail;
    int active_count;

    int[ORPHAN_Q_CAP] orphan_q;
    int orphan_head;
    int orphan_tail;

    long total_flow;
    int global_time;

    // Instrumentation metrics
    ulong augment_count;
    ulong orphan_count;
    ulong adoption_relocations;
    ulong growth_scans;
}
