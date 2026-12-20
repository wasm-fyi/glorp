module ir;

const usz MAX_IR_NODES = 512;
const usz MAX_SIM_MEM  = 256;
const usz MAX_ARGS     = 8;

enum IROp : char {
    CONST,
    ARG,
    LOCAL_ADDR,
    ADD,
    SUB,
    MUL,
    SHL,
    AND,
    OR,
    XOR,
    LOAD,
    STORE,
    CMP_EQ,
    CMP_LT,
    SELECT,
}

struct IRNode {
    IROp op;
    int left;
    int right;
    int third;     // condition or 3rd operand for SELECT
    long imm;      // CONST value, ARG index, or LOCAL_ADDR frame offset
    uint ref_count;
}

struct IRModule {
    IRNode[MAX_IR_NODES] nodes;
    uint count;
}

fn void ir_reset(IRModule* m) {
    m.count = 0;
}

fn int ir_add(IRModule* m, IROp op, int left, int right, int third, long imm) {
    if (m.count >= MAX_IR_NODES) return -1;
    int id = (int)m.count;
    m.nodes[id] = {
        .op = op,
        .left = left,
        .right = right,
        .third = third,
        .imm = imm,
        .ref_count = 0,
    };
    m.count += 1;
    if (left >= 0) m.nodes[left].ref_count += 1;
    if (right >= 0) m.nodes[right].ref_count += 1;
    if (third >= 0) m.nodes[third].ref_count += 1;
    return id;
}

fn int ir_const(IRModule* m, long v) { return ir_add(m, IROp.CONST, -1, -1, -1, v); }
fn int ir_arg(IRModule* m, long idx) { return ir_add(m, IROp.ARG, -1, -1, -1, idx); }
fn int ir_local(IRModule* m, long off) { return ir_add(m, IROp.LOCAL_ADDR, -1, -1, -1, off); }
fn int ir_bin(IRModule* m, IROp op, int l, int r) { return ir_add(m, op, l, r, -1, 0); }
fn int ir_load(IRModule* m, int addr) { return ir_add(m, IROp.LOAD, addr, -1, -1, 0); }
fn int ir_store(IRModule* m, int addr, int val) { return ir_add(m, IROp.STORE, addr, val, -1, 0); }
fn int ir_select(IRModule* m, int cc, int t, int f) { return ir_add(m, IROp.SELECT, t, f, cc, 0); }

struct EvalState {
    long[MAX_ARGS] args;
    long[MAX_SIM_MEM] mem;
    long[MAX_IR_NODES] cache;
    bool[MAX_IR_NODES] has_cache;
}

fn long ir_eval_node(IRModule* m, EvalState* st, int id) {
    if (id < 0 || (uint)id >= m.count) return 0;
    if (st.has_cache[id]) return st.cache[id];

    IRNode* n = &m.nodes[id];
    long res = 0;
    switch (n.op) {
        case IROp.CONST:
            res = n.imm;
        case IROp.ARG:
            res = st.args[(usz)n.imm & (MAX_ARGS - 1)];
        case IROp.LOCAL_ADDR:
            res = n.imm;
        case IROp.ADD:
            res = ir_eval_node(m, st, n.left) + ir_eval_node(m, st, n.right);
        case IROp.SUB:
            res = ir_eval_node(m, st, n.left) - ir_eval_node(m, st, n.right);
        case IROp.MUL:
            res = ir_eval_node(m, st, n.left) * ir_eval_node(m, st, n.right);
        case IROp.SHL: {
            long lhs = ir_eval_node(m, st, n.left);
            long rhs = ir_eval_node(m, st, n.right);
            res = lhs << (uint)(rhs & 63);
        }
        case IROp.AND:
            res = ir_eval_node(m, st, n.left) & ir_eval_node(m, st, n.right);
        case IROp.OR:
            res = ir_eval_node(m, st, n.left) | ir_eval_node(m, st, n.right);
        case IROp.XOR:
            res = ir_eval_node(m, st, n.left) ^ ir_eval_node(m, st, n.right);
        case IROp.LOAD: {
            long addr = ir_eval_node(m, st, n.left);
            usz idx = ((usz)addr >> 3) & (MAX_SIM_MEM - 1);
            res = st.mem[idx];
        }
        case IROp.STORE: {
            long addr = ir_eval_node(m, st, n.left);
            long val = ir_eval_node(m, st, n.right);
            usz idx = ((usz)addr >> 3) & (MAX_SIM_MEM - 1);
            st.mem[idx] = val;
            res = val;
        }
        case IROp.CMP_EQ:
            res = (ir_eval_node(m, st, n.left) == ir_eval_node(m, st, n.right)) ? 1 : 0;
        case IROp.CMP_LT:
            res = (ir_eval_node(m, st, n.left) < ir_eval_node(m, st, n.right)) ? 1 : 0;
        case IROp.SELECT: {
            long cc = ir_eval_node(m, st, n.third);
            long t = ir_eval_node(m, st, n.left);
            long f = ir_eval_node(m, st, n.right);
            res = (cc != 0) ? t : f;
        }
    }
    st.cache[id] = res;
    st.has_cache[id] = true;
    return res;
}
