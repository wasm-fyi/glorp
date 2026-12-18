module vm;

import ir;

extern(C) @nogc nothrow:

enum ValKind : ubyte {
    Int = 0,
    Clos = 1,
    Tup = 2,
}

struct Val {
    ValKind kind;
    long i;
    uint handle; // closure index or tuple index
}

struct EnvEntry {
    uint var_id;
    Val val;
    int prev;
}

struct SrcClosure {
    int expr_id;
    int env_head;
}

struct FlatClosure {
    uint fn_id;
    ubyte n_caps;
    uint cap_off;
}

struct TupleObj {
    ubyte len;
    uint off;
}

enum uint MAX_ENV_ENTRIES = 8192;
enum uint MAX_CLOSURES = 2048;
enum uint MAX_TUPLES = 2048;
enum uint MAX_HEAP_VALS = 16384;

struct VMHeap {
    EnvEntry[MAX_ENV_ENTRIES] envs;
    uint num_envs;
    SrcClosure[MAX_CLOSURES] src_clos;
    uint num_src_clos;
    FlatClosure[MAX_CLOSURES] flat_clos;
    uint num_flat_clos;
    TupleObj[MAX_TUPLES] tuples;
    uint num_tuples;
    Val[MAX_HEAP_VALS] heap_vals;
    uint num_heap_vals;
}

__gshared VMHeap g_vm;

void vm_reset() {
    g_vm.num_envs = 0;
    g_vm.num_src_clos = 0;
    g_vm.num_flat_clos = 0;
    g_vm.num_tuples = 0;
    g_vm.num_heap_vals = 0;
}

private int env_push(int head, uint var_id, Val v) {
    int idx = cast(int)g_vm.num_envs++;
    g_vm.envs[idx] = EnvEntry(var_id, v, head);
    return idx;
}

private Val env_lookup(int head, uint var_id) {
    int cur = head;
    while (cur >= 0) {
        if (g_vm.envs[cur].var_id == var_id) return g_vm.envs[cur].val;
        cur = g_vm.envs[cur].prev;
    }
    return Val(ValKind.Int, 0, 0);
}

private long eval_prim(PrimOp op, long a, long b) {
    final switch (op) {
        case PrimOp.Add: return a + b;
        case PrimOp.Sub: return a - b;
        case PrimOp.Mul: return a * b;
        case PrimOp.Eq:  return a == b ? 1 : 0;
        case PrimOp.Lt:  return a < b ? 1 : 0;
    }
}

Val eval_source(int expr_id, int env_head) {
    const ref Expr e = g_pool.exprs[expr_id];
    final switch (e.kind) {
        case ExprKind.Lit:
            return Val(ValKind.Int, e.imm, 0);
        case ExprKind.Var:
            return env_lookup(env_head, e.var_id);
        case ExprKind.Prim: {
            Val va = eval_source(e.a, env_head);
            Val vb = eval_source(e.b, env_head);
            return Val(ValKind.Int, eval_prim(e.op, va.i, vb.i), 0);
        }
        case ExprKind.If: {
            Val vc = eval_source(e.a, env_head);
            return vc.i != 0 ? eval_source(e.b, env_head) : eval_source(e.c, env_head);
        }
        case ExprKind.Tuple: {
            uint off = g_vm.num_heap_vals;
            for (ubyte i = 0; i < e.arity; i++) {
                Val item = eval_source(g_pool.arg_pool[e.list_off + i], env_head);
                g_vm.heap_vals[g_vm.num_heap_vals++] = item;
            }
            uint tid = g_vm.num_tuples++;
            g_vm.tuples[tid] = TupleObj(e.arity, off);
            return Val(ValKind.Tup, 0, tid);
        }
        case ExprKind.Proj: {
            Val vt = eval_source(e.a, env_head);
            const ref TupleObj t = g_vm.tuples[vt.handle];
            return g_vm.heap_vals[t.off + e.var_id];
        }
        case ExprKind.Let: {
            Val vv = eval_source(e.a, env_head);
            int next_env = env_push(env_head, e.var_id, vv);
            return eval_source(e.b, next_env);
        }
        case ExprKind.Lam: {
            uint cid = g_vm.num_src_clos++;
            g_vm.src_clos[cid] = SrcClosure(expr_id, env_head);
            return Val(ValKind.Clos, 0, cid);
        }
        case ExprKind.App: {
            Val vfn = eval_source(e.a, env_head);
            Val[MAX_PARAMS] args;
            for (ubyte i = 0; i < e.arity; i++) {
                args[i] = eval_source(g_pool.arg_pool[e.list_off + i], env_head);
            }
            const ref SrcClosure cl = g_vm.src_clos[vfn.handle];
            const ref Expr lam = g_pool.exprs[cl.expr_id];
            int call_env = cl.env_head;
            for (ubyte i = 0; i < lam.arity; i++) {
                call_env = env_push(call_env, g_pool.id_pool[lam.list_off + i], args[i]);
            }
            return eval_source(lam.a, call_env);
        }
        case ExprKind.LetRec: {
            uint c0 = g_vm.num_src_clos++;
            int rec_env = env_push(env_head, e.var_id, Val(ValKind.Clos, 0, c0));
            uint c1 = 0;
            if (e.arity == 2) {
                c1 = g_vm.num_src_clos++;
                rec_env = env_push(rec_env, e.var_id2, Val(ValKind.Clos, 0, c1));
                g_vm.src_clos[c1] = SrcClosure(e.b, rec_env);
            }
            g_vm.src_clos[c0] = SrcClosure(e.a, rec_env);
            return eval_source(e.c, rec_env);
        }
    }
}

Val eval_converted(int cexpr_id, const(Val)* params, const(Val)* env_slots, int local_head) {
    const ref CExpr ce = g_pool.cexprs[cexpr_id];
    final switch (ce.kind) {
        case CExprKind.Lit:
            return Val(ValKind.Int, ce.imm, 0);
        case CExprKind.Param:
            return params[ce.arity];
        case CExprKind.EnvLoad:
            return env_slots[ce.arity];
        case CExprKind.Local:
            return env_lookup(local_head, ce.id);
        case CExprKind.Prim: {
            Val va = eval_converted(ce.a, params, env_slots, local_head);
            Val vb = eval_converted(ce.b, params, env_slots, local_head);
            return Val(ValKind.Int, eval_prim(ce.op, va.i, vb.i), 0);
        }
        case CExprKind.If: {
            Val vc = eval_converted(ce.a, params, env_slots, local_head);
            return vc.i != 0
                ? eval_converted(ce.b, params, env_slots, local_head)
                : eval_converted(ce.c, params, env_slots, local_head);
        }
        case CExprKind.Tuple: {
            uint off = g_vm.num_heap_vals;
            for (ubyte i = 0; i < ce.arity; i++) {
                Val item = eval_converted(g_pool.carg_pool[ce.list_off + i], params, env_slots, local_head);
                g_vm.heap_vals[g_vm.num_heap_vals++] = item;
            }
            uint tid = g_vm.num_tuples++;
            g_vm.tuples[tid] = TupleObj(ce.arity, off);
            return Val(ValKind.Tup, 0, tid);
        }
        case CExprKind.Proj: {
            Val vt = eval_converted(ce.a, params, env_slots, local_head);
            const ref TupleObj t = g_vm.tuples[vt.handle];
            return g_vm.heap_vals[t.off + ce.id];
        }
        case CExprKind.Let: {
            Val vv = eval_converted(ce.a, params, env_slots, local_head);
            int next_loc = env_push(local_head, ce.id, vv);
            return eval_converted(ce.b, params, env_slots, next_loc);
        }
        case CExprKind.MakeClosure: {
            uint cap_off = g_vm.num_heap_vals;
            g_vm.num_heap_vals += ce.arity;
            for (ubyte i = 0; i < ce.arity; i++) {
                g_vm.heap_vals[cap_off + i] = eval_converted(g_pool.carg_pool[ce.list_off + i], params, env_slots, local_head);
            }
            uint cid = g_vm.num_flat_clos++;
            g_vm.flat_clos[cid] = FlatClosure(ce.id, ce.arity, cap_off);
            return Val(ValKind.Clos, 0, cid);
        }
        case CExprKind.CallClosure: {
            Val vfn = eval_converted(ce.a, params, env_slots, local_head);
            Val[MAX_PARAMS] call_params;
            for (ubyte i = 0; i < ce.arity; i++) {
                call_params[i] = eval_converted(g_pool.carg_pool[ce.list_off + i], params, env_slots, local_head);
            }
            const ref FlatClosure fc = g_vm.flat_clos[vfn.handle];
            const ref LiftedFunc lf = g_pool.funcs[fc.fn_id];
            const(Val)* child_env = fc.n_caps > 0 ? &g_vm.heap_vals[fc.cap_off] : null;
            return eval_converted(lf.body, &call_params[0], child_env, -1);
        }
        case CExprKind.LetRecClos: {
            uint c0 = g_vm.num_flat_clos++;
            uint off0 = g_vm.num_heap_vals;
            g_vm.num_heap_vals += ce.arity;
            g_vm.flat_clos[c0] = FlatClosure(cast(uint)ce.a, ce.arity, off0);

            int rec_loc = env_push(local_head, ce.id, Val(ValKind.Clos, 0, c0));
            uint c1 = 0;
            uint off1 = 0;
            if (ce.b == 2) {
                c1 = g_vm.num_flat_clos++;
                off1 = g_vm.num_heap_vals;
                g_vm.num_heap_vals += ce.arity2;
                g_vm.flat_clos[c1] = FlatClosure(ce.fn_id2, ce.arity2, off1);
                rec_loc = env_push(rec_loc, ce.id2, Val(ValKind.Clos, 0, c1));
            }

            // Fill flat capture slots after recursive closure handles are bound
            for (ubyte i = 0; i < ce.arity; i++) {
                g_vm.heap_vals[off0 + i] = eval_converted(g_pool.carg_pool[ce.list_off + i], params, env_slots, rec_loc);
            }
            if (ce.b == 2) {
                for (ubyte i = 0; i < ce.arity2; i++) {
                    g_vm.heap_vals[off1 + i] = eval_converted(g_pool.carg_pool[ce.list_off2 + i], params, env_slots, rec_loc);
                }
            }
            return eval_converted(ce.c, params, env_slots, rec_loc);
        }
    }
}
