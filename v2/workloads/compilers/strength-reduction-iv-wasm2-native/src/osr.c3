module osr;
import ssa;

const int REDUCE_TABLE_CAP = 256;

struct MemoEntry {
    bool used;
    SsaOp op;
    int a;
    int b;
    int res;
}

struct OsrContext {
    SsaGraph* g;
    int[ssa::MAX_NODES] dfn;
    int[ssa::MAX_NODES] low;
    bool[ssa::MAX_NODES] on_stack;
    int[ssa::MAX_NODES] stack;
    int sp;
    int dfs_num;
    MemoEntry[REDUCE_TABLE_CAP] memo;
    int reductions;
    int applies;
    int sccs_found;
    int iv_sccs;
}

fn void osr_init(OsrContext* ctx, SsaGraph* g) {
    ctx.g = g;
    ctx.sp = 0;
    ctx.dfs_num = 0;
    ctx.reductions = 0;
    ctx.applies = 0;
    ctx.sccs_found = 0;
    ctx.iv_sccs = 0;
    for (int i = 0; i < ssa::MAX_NODES; i++) {
        ctx.dfn[i] = 0;
        ctx.low[i] = 0;
        ctx.on_stack[i] = false;
    }
    for (int i = 0; i < REDUCE_TABLE_CAP; i++) {
        ctx.memo[i].used = false;
    }
}

fn int memo_lookup(OsrContext* ctx, SsaOp op, int a, int b) {
    uint h = (((uint)op * 2654435761) ^ ((uint)a * 2246822519) ^ ((uint)b * 3266489917)) & (REDUCE_TABLE_CAP - 1);
    for (int i = 0; i < REDUCE_TABLE_CAP; i++) {
        uint idx = (h + (uint)i) & (REDUCE_TABLE_CAP - 1);
        if (!ctx.memo[idx].used) return -1;
        if (ctx.memo[idx].op == op && ctx.memo[idx].a == a && ctx.memo[idx].b == b) {
            return ctx.memo[idx].res;
        }
    }
    return -1;
}

fn void memo_insert(OsrContext* ctx, SsaOp op, int a, int b, int res) {
    uint h = (((uint)op * 2654435761) ^ ((uint)a * 2246822519) ^ ((uint)b * 3266489917)) & (REDUCE_TABLE_CAP - 1);
    for (int i = 0; i < REDUCE_TABLE_CAP; i++) {
        uint idx = (h + (uint)i) & (REDUCE_TABLE_CAP - 1);
        if (!ctx.memo[idx].used) {
            ctx.memo[idx].used = true;
            ctx.memo[idx].op = op;
            ctx.memo[idx].a = a;
            ctx.memo[idx].b = b;
            ctx.memo[idx].res = res;
            return;
        }
    }
}

fn bool is_region_const(SsaGraph* g, int name_id, int hdr_block) {
    int id = ssa::resolve_copy(g, name_id);
    if (id < 0) return true;
    return g.nodes[id].header < 0 && g.nodes[id].block < hdr_block;
}

// Constant-fold or materialize region-constant expression in preheader
fn int apply_op(OsrContext* ctx, SsaOp op, int op1_in, int op2_in) {
    SsaGraph* g = ctx.g;
    int op1 = ssa::resolve_copy(g, op1_in);
    int op2 = ssa::resolve_copy(g, op2_in);

    int cached = memo_lookup(ctx, op, op1, op2);
    if (cached >= 0) return cached;

    ctx.applies++;

    // If op1 is itself an IV (nested derived IV), reduce recursively
    if (g.nodes[op1].header >= 0 && is_region_const(g, op2, g.nodes[op1].header)) {
        return reduce_iv(ctx, op, op1, op2);
    }

    int res = -1;
    // Constant folding when both operands are CONST
    if (g.nodes[op1].op == SsaOp.CONST && g.nodes[op2].op == SsaOp.CONST) {
        int v1 = g.nodes[op1].imm;
        int v2 = g.nodes[op2].imm;
        int v = 0;
        if (op == SsaOp.ADD) { v = v1 + v2; }
        else if (op == SsaOp.SUB) { v = v1 - v2; }
        else if (op == SsaOp.MUL) { v = v1 * v2; }
        res = ssa::add_const(g, v);
    } else {
        // Algebraic simplification with 0 / 1
        if (op == SsaOp.MUL && g.nodes[op2].op == SsaOp.CONST && g.nodes[op2].imm == 1) {
            res = op1;
        } else if (op == SsaOp.ADD && g.nodes[op2].op == SsaOp.CONST && g.nodes[op2].imm == 0) {
            res = op1;
        } else if (op == SsaOp.SUB && g.nodes[op2].op == SsaOp.CONST && g.nodes[op2].imm == 0) {
            res = op1;
        } else {
            res = ssa::add_node(g, op, ssa::BLOCK_PREHEADER, op1, op2, 0);
        }
    }
    memo_insert(ctx, op, op1, op2, res);
    return res;
}

// Recursively clone induction-variable SCC with scaled/shifted init & step
fn int reduce_iv(OsrContext* ctx, SsaOp op, int iv_in, int rc_in) {
    SsaGraph* g = ctx.g;
    int iv = ssa::resolve_copy(g, iv_in);
    int rc = ssa::resolve_copy(g, rc_in);

    int cached = memo_lookup(ctx, op, iv, rc);
    if (cached >= 0) return cached;

    ctx.reductions++;

    // Allocate placeholder node first so cyclic back-edge through PHI resolves cleanly
    SsaNode orig = g.nodes[iv];
    int new_id = ssa::add_node(g, orig.op, orig.block, -1, -1, orig.imm);
    g.nodes[new_id].header = orig.header;
    memo_insert(ctx, op, iv, rc, new_id);

    if (orig.op == SsaOp.PHI) {
        // Init value is reduced via apply(op, init, rc); back-edge value via reduce_iv
        int new_init = apply_op(ctx, op, orig.lhs, rc);
        int new_back = reduce_iv(ctx, op, orig.rhs, rc);
        g.nodes[new_id].lhs = new_init;
        g.nodes[new_id].rhs = new_back;
    } else if (orig.op == SsaOp.ADD || orig.op == SsaOp.SUB) {
        // Identify which operand is inside the IV SCC vs region-constant step
        int lhs_r = ssa::resolve_copy(g, orig.lhs);
        int rhs_r = ssa::resolve_copy(g, orig.rhs);
        int iv_part = lhs_r;
        int step_part = rhs_r;
        bool step_on_left = false;
        if (g.nodes[lhs_r].header != orig.header && g.nodes[rhs_r].header == orig.header) {
            iv_part = rhs_r;
            step_part = lhs_r;
            step_on_left = true;
        }
        int new_iv_part = reduce_iv(ctx, op, iv_part, rc);
        int new_step = (op == SsaOp.MUL) ? apply_op(ctx, SsaOp.MUL, step_part, rc) : step_part;
        if (step_on_left) {
            g.nodes[new_id].lhs = new_step;
            g.nodes[new_id].rhs = new_iv_part;
        } else {
            g.nodes[new_id].lhs = new_iv_part;
            g.nodes[new_id].rhs = new_step;
        }
    }

    return new_id;
}

fn void replace_node(OsrContext* ctx, int n) {
    SsaGraph* g = ctx.g;
    SsaOp op = g.nodes[n].op;
    if (op != SsaOp.MUL && op != SsaOp.ADD && op != SsaOp.SUB) return;

    int l = ssa::resolve_copy(g, g.nodes[n].lhs);
    int r = ssa::resolve_copy(g, g.nodes[n].rhs);

    int iv = -1;
    int rc = -1;
    if (g.nodes[l].header >= 0 && is_region_const(g, r, g.nodes[l].header)) {
        iv = l;
        rc = r;
    } else if (op != SsaOp.SUB && g.nodes[r].header >= 0 && is_region_const(g, l, g.nodes[r].header)) {
        iv = r;
        rc = l;
    }

    if (iv >= 0) {
        int reduced = reduce_iv(ctx, op, iv, rc);
        g.nodes[n].op = SsaOp.COPY;
        g.nodes[n].lhs = reduced;
        g.nodes[n].rhs = -1;
        g.nodes[n].header = g.nodes[reduced].header;
    }
}

fn void classify_scc(OsrContext* ctx, int* scc_nodes, int scc_len) {
    SsaGraph* g = ctx.g;
    ctx.sccs_found++;

    if (scc_len == 1) {
        int n = scc_nodes[0];
        // Self-loop check
        int l = ssa::resolve_copy(g, g.nodes[n].lhs);
        int r = ssa::resolve_copy(g, g.nodes[n].rhs);
        if (l != n && r != n) {
            g.nodes[n].header = -1;
            replace_node(ctx, n);
            return;
        }
    }

    // Multi-node SCC: find shallowest header block among nodes in SCC
    int hdr = 999999;
    bool[ssa::MAX_NODES] in_scc;
    for (int i = 0; i < ssa::MAX_NODES; i++) in_scc[i] = false;
    for (int i = 0; i < scc_len; i++) {
        int id = scc_nodes[i];
        in_scc[id] = true;
        if (g.nodes[id].block < hdr) hdr = g.nodes[id].block;
    }

    // Verify all operations in SCC are PHI, ADD, or SUB with external operands being region-const
    bool is_iv = true;
    for (int i = 0; i < scc_len; i++) {
        int id = scc_nodes[i];
        SsaOp op = g.nodes[id].op;
        if (op != SsaOp.PHI && op != SsaOp.ADD && op != SsaOp.SUB) {
            is_iv = false;
            break;
        }
        int l = ssa::resolve_copy(g, g.nodes[id].lhs);
        int r = ssa::resolve_copy(g, g.nodes[id].rhs);
        if (l >= 0 && !in_scc[l] && !is_region_const(g, l, hdr)) {
            is_iv = false;
            break;
        }
        if (r >= 0 && !in_scc[r] && !is_region_const(g, r, hdr)) {
            is_iv = false;
            break;
        }
    }

    if (is_iv) {
        ctx.iv_sccs++;
        for (int i = 0; i < scc_len; i++) {
            g.nodes[scc_nodes[i]].header = hdr;
        }
    } else {
        for (int i = 0; i < scc_len; i++) {
            g.nodes[scc_nodes[i]].header = -1;
            replace_node(ctx, scc_nodes[i]);
        }
    }
}

fn void tarjan_dfs(OsrContext* ctx, int n) {
    SsaGraph* g = ctx.g;
    ctx.dfs_num++;
    ctx.dfn[n] = ctx.dfs_num;
    ctx.low[n] = ctx.dfs_num;
    ctx.stack[ctx.sp] = n;
    ctx.sp++;
    ctx.on_stack[n] = true;

    int[2] ops = { g.nodes[n].lhs, g.nodes[n].rhs };
    for (int k = 0; k < 2; k++) {
        int dep = ops[k];
        if (dep < 0) continue;
        if (ctx.dfn[dep] == 0) {
            tarjan_dfs(ctx, dep);
            if (ctx.low[dep] < ctx.low[n]) ctx.low[n] = ctx.low[dep];
        } else if (ctx.on_stack[dep]) {
            if (ctx.dfn[dep] < ctx.low[n]) ctx.low[n] = ctx.dfn[dep];
        }
    }

    if (ctx.low[n] == ctx.dfn[n]) {
        int[ssa::MAX_NODES] scc;
        int scc_len = 0;
        while (true) {
            ctx.sp--;
            int w = ctx.stack[ctx.sp];
            ctx.on_stack[w] = false;
            scc[scc_len] = w;
            scc_len++;
            if (w == n) break;
        }
        classify_scc(ctx, &scc[0], scc_len);
    }
}

fn void run_osr(OsrContext* ctx) {
    int orig_count = ctx.g.num_nodes;
    for (int i = 0; i < orig_count; i++) {
        if (ctx.dfn[i] == 0) {
            tarjan_dfs(ctx, i);
        }
    }
}
