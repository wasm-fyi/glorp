module ssa;

const int MAX_NODES = 256;
const int BLOCK_PREHEADER = 0;
const int BLOCK_HEADER    = 1;
const int BLOCK_BODY      = 2;

enum SsaOp : char {
    CONST,
    PARAM,
    PHI,
    ADD,
    SUB,
    MUL,
    COPY
}

struct SsaNode {
    SsaOp op;
    int block;
    int lhs;    // for PHI: init value (from preheader)
    int rhs;    // for PHI: backedge value (from body)
    int imm;    // for CONST or PARAM index
    int header; // -1 if region-constant / non-IV, else loop header block
}

struct SsaGraph {
    SsaNode[MAX_NODES] nodes;
    int num_nodes;
    int[8] outputs;
    int num_outputs;
    int trip_count;
}

fn void graph_init(SsaGraph* g, int trips) {
    g.num_nodes = 0;
    g.num_outputs = 0;
    g.trip_count = trips;
    for (int i = 0; i < MAX_NODES; i++) {
        g.nodes[i].op = SsaOp.CONST;
        g.nodes[i].block = BLOCK_PREHEADER;
        g.nodes[i].lhs = -1;
        g.nodes[i].rhs = -1;
        g.nodes[i].imm = 0;
        g.nodes[i].header = -1;
    }
}

fn int add_node(SsaGraph* g, SsaOp op, int block, int lhs, int rhs, int imm) {
    if (g.num_nodes >= MAX_NODES) return -1;
    int id = g.num_nodes;
    g.num_nodes++;
    g.nodes[id].op = op;
    g.nodes[id].block = block;
    g.nodes[id].lhs = lhs;
    g.nodes[id].rhs = rhs;
    g.nodes[id].imm = imm;
    g.nodes[id].header = -1;
    return id;
}

fn int add_const(SsaGraph* g, int val) {
    return add_node(g, SsaOp.CONST, BLOCK_PREHEADER, -1, -1, val);
}

fn int add_param(SsaGraph* g, int idx) {
    return add_node(g, SsaOp.PARAM, BLOCK_PREHEADER, -1, -1, idx);
}

fn int add_phi(SsaGraph* g, int block, int init_val, int back_val) {
    return add_node(g, SsaOp.PHI, block, init_val, back_val, 0);
}

fn void add_output(SsaGraph* g, int node_id) {
    if (g.num_outputs < 8) {
        g.outputs[g.num_outputs] = node_id;
        g.num_outputs++;
    }
}

fn int resolve_copy(SsaGraph* g, int id) {
    int cur = id;
    while (cur >= 0 && g.nodes[cur].op == SsaOp.COPY) {
        cur = g.nodes[cur].lhs;
    }
    return cur;
}

// Evaluate SSA loop graph for `trip_count` iterations with given parameters,
// returning an accumulated 64-bit hash of every output at every iteration.
fn ulong eval_graph(SsaGraph* g, int* params, int num_params) {
    int[MAX_NODES] vals;
    int[MAX_NODES] next_phi;

    for (int i = 0; i < g.num_nodes; i++) {
        vals[i] = 0;
        next_phi[i] = 0;
    }

    // 1. Evaluate preheader constants and params
    for (int i = 0; i < g.num_nodes; i++) {
        if (g.nodes[i].block == BLOCK_PREHEADER) {
            SsaOp op = g.nodes[i].op;
            if (op == SsaOp.CONST) {
                vals[i] = g.nodes[i].imm;
            } else if (op == SsaOp.PARAM) {
                int pi = g.nodes[i].imm;
                vals[i] = (pi >= 0 && pi < num_params) ? params[pi] : 0;
            } else if (op == SsaOp.ADD) {
                vals[i] = vals[resolve_copy(g, g.nodes[i].lhs)] + vals[resolve_copy(g, g.nodes[i].rhs)];
            } else if (op == SsaOp.SUB) {
                vals[i] = vals[resolve_copy(g, g.nodes[i].lhs)] - vals[resolve_copy(g, g.nodes[i].rhs)];
            } else if (op == SsaOp.MUL) {
                vals[i] = vals[resolve_copy(g, g.nodes[i].lhs)] * vals[resolve_copy(g, g.nodes[i].rhs)];
            } else if (op == SsaOp.COPY) {
                vals[i] = vals[resolve_copy(g, g.nodes[i].lhs)];
            }
        }
    }

    // Initialize PHIs from preheader lhs
    for (int i = 0; i < g.num_nodes; i++) {
        if (g.nodes[i].op == SsaOp.PHI) {
            vals[i] = vals[resolve_copy(g, g.nodes[i].lhs)];
        }
    }

    ulong h = 0xcbf29ce484222325;
    for (int iter = 0; iter < g.trip_count; iter++) {
        // Evaluate loop header non-PHI and loop body nodes in topological order
        for (int pass = 0; pass < 2; pass++) {
            int target_blk = (pass == 0) ? BLOCK_HEADER : BLOCK_BODY;
            for (int i = 0; i < g.num_nodes; i++) {
                if (g.nodes[i].block != target_blk) continue;
                SsaOp op = g.nodes[i].op;
                if (op == SsaOp.PHI) continue;
                int l = resolve_copy(g, g.nodes[i].lhs);
                int r = resolve_copy(g, g.nodes[i].rhs);
                if (op == SsaOp.ADD) {
                    vals[i] = vals[l] + vals[r];
                } else if (op == SsaOp.SUB) {
                    vals[i] = vals[l] - vals[r];
                } else if (op == SsaOp.MUL) {
                    vals[i] = vals[l] * vals[r];
                } else if (op == SsaOp.COPY) {
                    vals[i] = vals[l];
                }
            }
        }

        // Record outputs at this iteration
        for (int oi = 0; oi < g.num_outputs; oi++) {
            int oid = resolve_copy(g, g.outputs[oi]);
            h ^= (ulong)(uint)vals[oid];
            h *= 0x100000001b3;
        }

        // Latch PHIs from rhs
        for (int i = 0; i < g.num_nodes; i++) {
            if (g.nodes[i].op == SsaOp.PHI) {
                int rid = resolve_copy(g, g.nodes[i].rhs);
                next_phi[i] = vals[rid];
            }
        }
        for (int i = 0; i < g.num_nodes; i++) {
            if (g.nodes[i].op == SsaOp.PHI) {
                vals[i] = next_phi[i];
            }
        }
    }

    return h;
}
