module types;

alias Double2 = double[<2>];
alias Int4 = int[<4>];

const int MAX_NODES = 1600;
const int MAX_DIR_EDGES = 65536;
const int MAX_RAW_EDGES = 32768;
const int MAX_LEVELS = 12;

const int COMM_HASH_CAP = 4096;
const int COMM_HASH_MASK = COMM_HASH_CAP - 1;

const int EDGE_HASH_CAP = 65536;
const int EDGE_HASH_MASK = EDGE_HASH_CAP - 1;

struct RawEdge {
    int u;
    int v;
    double w;
}

struct WeightedGraph {
    int num_nodes;
    int num_dir_edges;
    double total_weight_2m;
    int[MAX_NODES + 1] offsets;
    int[MAX_DIR_EDGES] targets;
    double[MAX_DIR_EDGES] weights;
    double[MAX_NODES] self_loops;
    double[MAX_NODES] node_deg;
}

struct NeighborCommMap {
    int[COMM_HASH_CAP] keys;
    double[COMM_HASH_CAP] vals;
    uint[COMM_HASH_CAP] stamps;
    int[MAX_NODES] touched;
    int touched_count;
    uint cur_stamp;
}

struct EdgeAggMap {
    ulong[EDGE_HASH_CAP] keys;
    double[EDGE_HASH_CAP] vals;
    uint[EDGE_HASH_CAP] stamps;
    int[MAX_RAW_EDGES] used_slots;
    int used_count;
    uint cur_stamp;
}

struct LevelSummary {
    int nodes_in;
    int comms_out;
    int sweeps;
    ulong moves;
    double modularity;
}

struct LouvainResult {
    int num_levels;
    int final_comms;
    double final_modularity;
    double verified_modularity;
    ulong total_moves;
    bool conservation_ok;
    LevelSummary[MAX_LEVELS] levels;
}

struct LouvainWorkspace {
    // Original graph + ping-pong coarsened graphs
    WeightedGraph g_orig;
    WeightedGraph g_a;
    WeightedGraph g_b;

    // Edge builder staging buffer
    RawEdge[MAX_RAW_EDGES] raw_edges;
    int raw_edge_count;
    int[MAX_NODES] deg_scratch;
    int[MAX_NODES] cursor_scratch;

    // Dynamic community state
    int[MAX_NODES] comm;
    int[MAX_NODES] comm_size;
    double[MAX_NODES] sigma_tot;
    double[MAX_NODES] sigma_in;

    // Fast-Louvain active queue & deterministic node permutation
    int[MAX_NODES] order;
    int[MAX_NODES] queue;
    char[MAX_NODES] in_queue;

    // Coarsening renumbering & full dendrogram mapping
    int[MAX_NODES] renum;
    int[MAX_NODES] global_comm;
    int[MAX_NODES] canon_map;

    // Verification scratch arrays
    double[MAX_NODES] verify_in;
    double[MAX_NODES] verify_tot;

    // Hash maps
    NeighborCommMap nb_map;
    EdgeAggMap edge_map;
}

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong mix64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 0x9e3779b97f4a7c15;
    h ^= h >> 30;
    h *= 0xbf58476d1ce4e5b9;
    h ^= h >> 27;
    return h;
}

fn double abs_f64(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn long round_i64(double v) @inline {
    if (v >= 0.0) return (long)(v + 0.5);
    return (long)(v - 0.5);
}
