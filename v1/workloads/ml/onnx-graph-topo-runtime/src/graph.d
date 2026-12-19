module graph;

extern(C) @nogc nothrow:

enum uint MAX_TENSORS = 64;
enum uint MAX_OPS = 48;

enum OpKind : ubyte {
    CONV2D = 0,
    BATCH_NORM_SILU = 1,
    MAX_POOL_2X2 = 2,
    RESIDUAL_ADD = 3,
    CHANNEL_CONCAT = 4,
    GLOBAL_AVG_POOL = 5,
    GEMM = 6,
    LAYERNORM = 7,
    SOFTMAX = 8
}

struct TensorDesc {
    uint id;
    uint c;
    uint h;
    uint w;
    uint num_elems;
    uint byte_size;
    ubyte is_input;
    ubyte is_output;
    ubyte is_weight;
    int producer_op;
    int first_use;
    int last_use;
    uint arena_offset;
    uint naive_offset;
    uint weight_offset;
}

struct OpNode {
    uint id;
    OpKind kind;
    int[2] inputs;
    uint num_inputs;
    int output;
    int weight_tensor;
    int bias_tensor;
    uint k_size;
    uint stride;
    uint pad;
    uint groups;
    ubyte apply_relu;
}

struct ComputeGraph {
    TensorDesc[MAX_TENSORS] tensors;
    uint num_tensors;
    OpNode[MAX_OPS] ops;
    uint num_ops;
    uint[MAX_OPS] topo_order;
    uint topo_len;
}

void graph_init(ComputeGraph* g) {
    g.num_tensors = 0;
    g.num_ops = 0;
    g.topo_len = 0;
}

int graph_add_tensor(ComputeGraph* g, uint c, uint h, uint w,
                     ubyte is_input, ubyte is_output, ubyte is_weight) {
    if (g.num_tensors >= MAX_TENSORS) return -1;
    uint id = g.num_tensors++;
    TensorDesc* t = &g.tensors[id];
    t.id = id;
    t.c = c;
    t.h = h;
    t.w = w;
    t.num_elems = c * h * w;
    uint raw_bytes = t.num_elems * 4u;
    t.byte_size = (raw_bytes + 15u) & ~15u;
    t.is_input = is_input;
    t.is_output = is_output;
    t.is_weight = is_weight;
    t.producer_op = -1;
    t.first_use = -1;
    t.last_use = -1;
    t.arena_offset = 0;
    t.naive_offset = 0;
    t.weight_offset = 0;
    return cast(int)id;
}

int graph_add_op(ComputeGraph* g, OpKind kind, int in0, int in1, uint num_inputs,
                 int output, int weight_t, int bias_t,
                 uint k_size, uint stride, uint pad, uint groups, ubyte apply_relu) {
    if (g.num_ops >= MAX_OPS) return -1;
    uint id = g.num_ops++;
    OpNode* op = &g.ops[id];
    op.id = id;
    op.kind = kind;
    op.inputs[0] = in0;
    op.inputs[1] = in1;
    op.num_inputs = num_inputs;
    op.output = output;
    op.weight_tensor = weight_t;
    op.bias_tensor = bias_t;
    op.k_size = k_size;
    op.stride = stride;
    op.pad = pad;
    op.groups = groups;
    op.apply_relu = apply_relu;
    if (output >= 0 && output < cast(int)g.num_tensors) {
        g.tensors[output].producer_op = cast(int)id;
    }
    return cast(int)id;
}

/*
 * Deterministic Kahn's topological sort with tie-breaking by lowest OpNode id.
 * Returns true if the graph is a valid DAG and all ops are scheduled.
 */
bool topological_sort(ComputeGraph* g) {
    uint n = g.num_ops;
    uint[MAX_OPS] indegree;
    bool[MAX_OPS] scheduled;
    for (uint i = 0; i < n; i++) {
        indegree[i] = 0;
        scheduled[i] = false;
    }

    for (uint i = 0; i < n; i++) {
        OpNode* op = &g.ops[i];
        for (uint k = 0; k < op.num_inputs; k++) {
            int tid = op.inputs[k];
            if (tid >= 0) {
                int prod = g.tensors[tid].producer_op;
                if (prod >= 0) {
                    indegree[i]++;
                }
            }
        }
    }

    g.topo_len = 0;
    for (uint step = 0; step < n; step++) {
        int picked = -1;
        for (uint i = 0; i < n; i++) {
            if (!scheduled[i] && indegree[i] == 0) {
                picked = cast(int)i;
                break;
            }
        }
        if (picked < 0) return false; /* Cycle detected */

        scheduled[picked] = true;
        g.topo_order[g.topo_len++] = cast(uint)picked;

        int out_tid = g.ops[picked].output;
        for (uint j = 0; j < n; j++) {
            if (scheduled[j]) continue;
            OpNode* consumer = &g.ops[j];
            for (uint k = 0; k < consumer.num_inputs; k++) {
                if (consumer.inputs[k] == out_tid) {
                    if (indegree[j] > 0) indegree[j]--;
                }
            }
        }
    }
    return g.topo_len == n;
}
