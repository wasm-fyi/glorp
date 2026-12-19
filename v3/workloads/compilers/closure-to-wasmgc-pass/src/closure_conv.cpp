#include "ir.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace cc {

struct VarSet {
    uint32_t vars[16];
    uint32_t count;

    void add(uint32_t v) {
        for (uint32_t i = 0; i < count; i++) {
            if (vars[i] == v) return;
        }
        if (count < 16u) vars[count++] = v;
    }

    void remove(uint32_t v) {
        for (uint32_t i = 0; i < count; i++) {
            if (vars[i] == v) {
                vars[i] = vars[--count];
                return;
            }
        }
    }

    void merge(const VarSet& o) {
        for (uint32_t i = 0; i < o.count; i++) add(o.vars[i]);
    }
};

static Expr* mk_lit(int32_t v) {
    auto* e = new Expr{};
    e->kind = ExprKind::Lit;
    e->imm = v;
    return e;
}

static Expr* mk_var(int32_t id) {
    auto* e = new Expr{};
    e->kind = ExprKind::Var;
    e->imm = id;
    return e;
}

static Expr* mk_lam(int32_t param, Expr* body) {
    auto* e = new Expr{};
    e->kind = ExprKind::Lam;
    e->param = param;
    e->a = body;
    return e;
}

static Expr* mk_app(Expr* fn, Expr* arg, bool is_tail) {
    auto* e = new Expr{};
    e->kind = ExprKind::App;
    e->is_tail = is_tail;
    e->a = fn;
    e->b = arg;
    return e;
}

static Expr* mk_let(int32_t var, Expr* rhs, Expr* body) {
    auto* e = new Expr{};
    e->kind = ExprKind::Let;
    e->param = var;
    e->a = rhs;
    e->b = body;
    return e;
}

static Expr* mk_letrec(int32_t var, Expr* fn_lam, Expr* body) {
    auto* e = new Expr{};
    e->kind = ExprKind::LetRec;
    e->param = var;
    e->a = fn_lam;
    e->b = body;
    return e;
}

static Expr* mk_bin(BinOpKind op, Expr* l, Expr* r) {
    auto* e = new Expr{};
    e->kind = ExprKind::BinOp;
    e->binop = op;
    e->a = l;
    e->b = r;
    return e;
}

static Expr* mk_if0(Expr* cond, Expr* t, Expr* f) {
    auto* e = new Expr{};
    e->kind = ExprKind::IfZero;
    e->a = cond;
    e->b = t;
    e->c = f;
    return e;
}

static void collect_fv(const Expr* e, VarSet& out) {
    if (!e) return;
    switch (e->kind) {
        case ExprKind::Lit:
            break;
        case ExprKind::Var:
            out.add(static_cast<uint32_t>(e->imm));
            break;
        case ExprKind::Lam: {
            VarSet sub{};
            collect_fv(e->a, sub);
            sub.remove(static_cast<uint32_t>(e->param));
            out.merge(sub);
            break;
        }
        case ExprKind::Let:
        case ExprKind::LetRec: {
            VarSet sub_rhs{};
            collect_fv(e->a, sub_rhs);
            if (e->kind == ExprKind::LetRec) sub_rhs.remove(static_cast<uint32_t>(e->param));
            VarSet sub_body{};
            collect_fv(e->b, sub_body);
            sub_body.remove(static_cast<uint32_t>(e->param));
            out.merge(sub_rhs);
            out.merge(sub_body);
            break;
        }
        case ExprKind::App:
        case ExprKind::BinOp:
            collect_fv(e->a, out);
            collect_fv(e->b, out);
            break;
        case ExprKind::IfZero:
            collect_fv(e->a, out);
            collect_fv(e->b, out);
            collect_fv(e->c, out);
            break;
    }
}

struct PassState {
    ClosedFn fns[32];
    uint32_t n_fns;
    GcEnvStructDesc structs[32];
    uint32_t n_structs;
    TypedFnTableEntry table[32];
    uint32_t n_table;
    uint32_t tail_calls_emitted;
    uint32_t call_refs_emitted;
};

static void push_op(ClosedFn* fn, ClosedOpKind k, uint8_t sub, uint16_t idx, int32_t imm) {
    if (fn->n_ops >= 32u) return;
    fn->ops[fn->n_ops++] = ClosedOp{ k, sub, idx, imm };
}

static int32_t find_env_slot(const ClosedFn* fn, uint32_t var_id) {
    for (uint32_t i = 0; i < fn->n_free; i++) {
        if (fn->free_vars[i] == var_id) return static_cast<int32_t>(i);
    }
    return -1;
}

static uint32_t lower_expr(PassState* st, ClosedFn* cur_fn, int32_t bound_param, const Expr* e) {
    if (!e) return 0u;
    switch (e->kind) {
        case ExprKind::Lit:
            push_op(cur_fn, ClosedOpKind::Lit, 0u, 0u, e->imm);
            return 1u;
        case ExprKind::Var: {
            if (e->imm == bound_param) {
                push_op(cur_fn, ClosedOpKind::Arg, 0u, 0u, e->imm);
            } else {
                int32_t slot = find_env_slot(cur_fn, static_cast<uint32_t>(e->imm));
                push_op(cur_fn, ClosedOpKind::GetEnv, 0u,
                        slot >= 0 ? static_cast<uint16_t>(slot) : 0u, e->imm);
            }
            return 1u;
        }
        case ExprKind::BinOp:
            lower_expr(st, cur_fn, bound_param, e->a);
            lower_expr(st, cur_fn, bound_param, e->b);
            push_op(cur_fn, ClosedOpKind::BinOp, static_cast<uint8_t>(e->binop), 0u, 0);
            return 1u;
        case ExprKind::App: {
            lower_expr(st, cur_fn, bound_param, e->a);
            lower_expr(st, cur_fn, bound_param, e->b);
            if (e->is_tail) {
                push_op(cur_fn, ClosedOpKind::ReturnCallRef, 0u, 0u, 0);
                st->tail_calls_emitted++;
            } else {
                push_op(cur_fn, ClosedOpKind::CallRef, 0u, 0u, 0);
                st->call_refs_emitted++;
            }
            return 1u;
        }
        case ExprKind::IfZero: {
            lower_expr(st, cur_fn, bound_param, e->a);
            push_op(cur_fn, ClosedOpKind::IfZero, 0u, 0u, 0);
            lower_expr(st, cur_fn, bound_param, e->b);
            lower_expr(st, cur_fn, bound_param, e->c);
            return 1u;
        }
        case ExprKind::Let:
        case ExprKind::LetRec: {
            lower_expr(st, cur_fn, bound_param, e->a);
            lower_expr(st, cur_fn, e->param, e->b);
            return 1u;
        }
        case ExprKind::Lam: {
            VarSet fv{};
            collect_fv(e, fv);
            uint32_t fn_id = st->n_fns++;
            uint32_t sid = st->n_structs++;
            ClosedFn* child = &st->fns[fn_id];
            child->fn_id = fn_id;
            child->env_struct_id = sid;
            child->n_free = (fv.count <= 8u) ? fv.count : 8u;

            GcEnvStructDesc* desc = &st->structs[sid];
            desc->struct_id = sid;
            desc->n_fields = child->n_free;
            for (uint32_t i = 0; i < child->n_free; i++) {
                child->free_vars[i] = fv.vars[i];
                desc->fields[i] = EnvFieldDesc{ fv.vars[i], static_cast<uint16_t>(i), true };
            }

            uint32_t tslot = st->n_table++;
            st->table[tslot] = TypedFnTableEntry{ tslot, fn_id, sid, 0u, 0u };

            lower_expr(st, child, e->param, e->a);
            push_op(child, ClosedOpKind::Ret, 0u, 0u, 0);

            push_op(cur_fn, ClosedOpKind::MkClosure, static_cast<uint8_t>(child->n_free),
                    static_cast<uint16_t>(fn_id), static_cast<int32_t>(sid));
            return 1u;
        }
    }
    return 0u;
}

/* Tail-called C++ pass verifier over lowered closure bytecode */
__attribute__((noinline))
static uint32_t verify_ops_tail(const PassState* st, uint32_t fn_idx, uint32_t op_idx, uint32_t acc) {
    if (fn_idx >= st->n_fns) return acc;
    const ClosedFn* fn = &st->fns[fn_idx];
    if (op_idx >= fn->n_ops) {
        [[clang::musttail]] return verify_ops_tail(st, fn_idx + 1u, 0u, acc ^ (fn->env_struct_id * 131u));
    }
    const ClosedOp& op = fn->ops[op_idx];
    uint32_t next_acc = (acc * 16777619u) ^
                        (static_cast<uint32_t>(op.kind) << 24) ^
                        (static_cast<uint32_t>(op.idx) << 8) ^
                        static_cast<uint32_t>(op.imm);
    [[clang::musttail]] return verify_ops_tail(st, fn_idx, op_idx + 1u, next_acc);
}

uint32_t run_closure_conversion_pass() {
    auto* st = new PassState{};

    /* Build a realistic higher-order program with nested lambdas, letrec, and tail calls:
     * let make_affine = \a. \b. \x. (a * x + b) in
     * letrec loop = \n. ifz(n, 0, loop(n - 1) [tail]) in
     * let f = make_affine(3)(7) in
     * f(loop(10))
     */
    Expr* body_poly = mk_bin(BinOpKind::Add,
                             mk_bin(BinOpKind::Mul, mk_var(1), mk_var(3)),
                             mk_var(2));
    Expr* lam_x = mk_lam(3, body_poly);
    Expr* lam_b = mk_lam(2, lam_x);
    Expr* lam_a = mk_lam(1, lam_b);

    Expr* rec_step = mk_if0(
        mk_var(10),
        mk_lit(42),
        mk_app(mk_var(11), mk_bin(BinOpKind::Sub, mk_var(10), mk_lit(1)), true)
    );
    Expr* rec_lam = mk_lam(10, rec_step);

    Expr* compose_lam = mk_lam(20,
        mk_lam(21,
            mk_lam(22,
                mk_app(mk_var(20), mk_app(mk_var(21), mk_var(22), false), true))));

    Expr* prog = mk_let(30, lam_a,
                    mk_letrec(11, rec_lam,
                        mk_let(31, compose_lam,
                            mk_app(mk_app(mk_var(30), mk_lit(3), false),
                                   mk_app(mk_var(11), mk_lit(12), false), true))));

    ClosedFn* root_fn = &st->fns[st->n_fns++];
    root_fn->fn_id = 0u;
    root_fn->env_struct_id = st->n_structs++;
    lower_expr(st, root_fn, -1, prog);
    push_op(root_fn, ClosedOpKind::Ret, 0u, 0u, 0);

    uint32_t ver_hash = verify_ops_tail(st, 0u, 0u, 0x811c9dc5u);

    /* Serialize lowered functions and ops for WasmGC closure runtime */
    auto* flat_fns = new FlatClosedFn[st->n_fns]{};
    uint32_t total_ops = 0u;
    for (uint32_t i = 0; i < st->n_fns; i++) total_ops += st->fns[i].n_ops;
    auto* flat_ops = new FlatClosedOp[total_ops ? total_ops : 1u]{};

    uint32_t cursor = 0u;
    for (uint32_t i = 0; i < st->n_fns; i++) {
        const ClosedFn& cf = st->fns[i];
        flat_fns[i].fn_id = cf.fn_id;
        flat_fns[i].env_struct_id = cf.env_struct_id;
        flat_fns[i].n_free = cf.n_free;
        flat_fns[i].op_offset = cursor;
        flat_fns[i].n_ops = cf.n_ops;
        flat_fns[i].table_slot = i & 3u;
        flat_fns[i].flags = (cf.n_free > 0u) ? 1u : 0u;
        for (uint32_t k = 0; k < cf.n_ops; k++) {
            flat_ops[cursor++] = FlatClosedOp{
                static_cast<uint32_t>(cf.ops[k].kind),
                static_cast<uint32_t>(cf.ops[k].subop),
                static_cast<uint32_t>(cf.ops[k].idx),
                cf.ops[k].imm
            };
        }
    }

    uint64_t gc_res = gc_exec_closure_suite(
        static_cast<uint32_t>(reinterpret_cast<uintptr_t>(flat_fns)), st->n_fns,
        static_cast<uint32_t>(reinterpret_cast<uintptr_t>(flat_ops)), total_ops,
        ver_hash
    );

    uint32_t struct_hash = XXH32(st->structs, st->n_structs * sizeof(GcEnvStructDesc), ver_hash);
    uint32_t tbl_hash = XXH32(st->table, st->n_table * sizeof(TypedFnTableEntry), struct_hash);
    uint32_t gc_lo = static_cast<uint32_t>(gc_res & 0xffffffffu);
    uint32_t gc_hi = static_cast<uint32_t>(gc_res >> 32);
    return tbl_hash ^ gc_lo ^ gc_hi ^ (st->tail_calls_emitted * 2654435761u) ^ st->call_refs_emitted;
}

} // namespace cc
