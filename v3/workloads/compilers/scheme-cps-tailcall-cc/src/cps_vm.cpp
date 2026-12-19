#include "cps_vm.hpp"

namespace scm {

enum class ValKind : uint8_t {
    Int,
    Bool,
    Nil,
    Pair,
    Box,
    Closure,
};

struct PairObj;
struct BoxObj;
struct ClosureObj;

struct Val {
    ValKind kind;
    int32_t ival;
    void *ptr;
};

struct PairObj {
    Val car;
    Val cdr;
};

struct BoxObj {
    Val val;
};

struct ClosureObj {
    uint32_t fn_id;
    uint32_t ncaps;
    Val *caps;
};

static inline Val mk_int(int32_t v) { return Val{ValKind::Int, v, nullptr}; }
static inline Val mk_bool(bool b) { return Val{ValKind::Bool, b ? 1 : 0, nullptr}; }
static inline Val mk_nil() { return Val{ValKind::Nil, 0, nullptr}; }

struct CpsVm {
    const FlatModule &mod;
    Val regs[256];
    Val scratch[64];
    uint64_t tail_calls = 0;
    uint64_t closure_allocs = 0;
    uint64_t pair_allocs = 0;
    uint64_t prim_steps = 0;
};

static Val eval_val(CpsVm *vm, const FlatVal &fv, Val *locals, ClosureObj *clos) {
    switch (fv.kind) {
        case FlatValKind::Int: return mk_int(fv.ival);
        case FlatValKind::Bool: return mk_bool(fv.ival != 0);
        case FlatValKind::Nil: return mk_nil();
        case FlatValKind::Local: return locals[fv.slot];
        case FlatValKind::EnvSlot: return clos->caps[fv.slot];
        case FlatValKind::MakeClosure: {
            ClosureObj *c = alloc_obj<ClosureObj>();
            c->fn_id = fv.fn_id;
            c->ncaps = fv.caps.len;
            if (fv.caps.len > 0) {
                c->caps = alloc_arr<Val>(fv.caps.len);
                for (uint32_t i = 0; i < fv.caps.len; i++) {
                    c->caps[i] = eval_val(vm, fv.caps[i], locals, clos);
                }
            }
            vm->closure_allocs++;
            return Val{ValKind::Closure, 0, c};
        }
    }
    return mk_nil();
}

static Val eval_prim(CpsVm *vm, PrimOp op, const Vec<FlatVal> &args, Val *locals, ClosureObj *clos) {
    vm->prim_steps++;
    Val a0 = args.len > 0 ? eval_val(vm, args[0], locals, clos) : mk_nil();
    Val a1 = args.len > 1 ? eval_val(vm, args[1], locals, clos) : mk_nil();

    switch (op) {
        case PrimOp::Add: return mk_int(a0.ival + a1.ival);
        case PrimOp::Sub: return mk_int(a0.ival - a1.ival);
        case PrimOp::Mul: return mk_int(a0.ival * a1.ival);
        case PrimOp::Div: return mk_int(a1.ival != 0 ? a0.ival / a1.ival : 0);
        case PrimOp::Mod: return mk_int(a1.ival != 0 ? a0.ival % a1.ival : 0);
        case PrimOp::Eq: return mk_bool(a0.ival == a1.ival);
        case PrimOp::Lt: return mk_bool(a0.ival < a1.ival);
        case PrimOp::Le: return mk_bool(a0.ival <= a1.ival);
        case PrimOp::Gt: return mk_bool(a0.ival > a1.ival);
        case PrimOp::Ge: return mk_bool(a0.ival >= a1.ival);
        case PrimOp::ZeroP: return mk_bool(a0.kind == ValKind::Int && a0.ival == 0);
        case PrimOp::Not: return mk_bool(a0.kind == ValKind::Bool && a0.ival == 0);
        case PrimOp::Cons: {
            PairObj *p = alloc_obj<PairObj>();
            p->car = a0;
            p->cdr = a1;
            vm->pair_allocs++;
            return Val{ValKind::Pair, 0, p};
        }
        case PrimOp::Car: return static_cast<PairObj *>(a0.ptr)->car;
        case PrimOp::Cdr: return static_cast<PairObj *>(a0.ptr)->cdr;
        case PrimOp::NullP: return mk_bool(a0.kind == ValKind::Nil);
        case PrimOp::PairP: return mk_bool(a0.kind == ValKind::Pair);
        case PrimOp::NumP: return mk_bool(a0.kind == ValKind::Int);
        case PrimOp::EqP: {
            if (a0.kind != a1.kind) return mk_bool(false);
            if (a0.kind == ValKind::Int || a0.kind == ValKind::Bool) return mk_bool(a0.ival == a1.ival);
            if (a0.kind == ValKind::Nil) return mk_bool(true);
            return mk_bool(a0.ptr == a1.ptr);
        }
        case PrimOp::MakeBox: {
            BoxObj *b = alloc_obj<BoxObj>();
            b->val = a0;
            return Val{ValKind::Box, 0, b};
        }
        case PrimOp::Unbox: return static_cast<BoxObj *>(a0.ptr)->val;
        case PrimOp::SetBox: {
            static_cast<BoxObj *>(a0.ptr)->val = a1;
            return mk_nil();
        }
    }
    return mk_nil();
}

// Forward declarations for guaranteed-tail-call dispatch table
using StepFn = int32_t (*)(CpsVm *vm, const FlatExpr *e, Val *locals, ClosureObj *clos);

static int32_t step_dispatch(CpsVm *vm, const FlatExpr *e, Val *locals, ClosureObj *clos);

static int32_t step_halt(CpsVm *vm, const FlatExpr *e, Val *locals, ClosureObj *clos) {
    Val v = eval_val(vm, e->val, locals, clos);
    return v.ival;
}

static int32_t step_letprim(CpsVm *vm, const FlatExpr *e, Val *locals, ClosureObj *clos) {
    locals[e->dst_local] = eval_prim(vm, e->prim, e->args, locals, clos);
    [[clang::musttail]] return step_dispatch(vm, e->next, locals, clos);
}

static int32_t step_if(CpsVm *vm, const FlatExpr *e, Val *locals, ClosureObj *clos) {
    Val cv = eval_val(vm, e->val, locals, clos);
    bool truthy = !(cv.kind == ValKind::Bool && cv.ival == 0);
    const FlatExpr *next = truthy ? e->next : e->else_br;
    [[clang::musttail]] return step_dispatch(vm, next, locals, clos);
}

static int32_t step_direct_tail(CpsVm *vm, const FlatExpr *e, Val *locals, ClosureObj *clos) {
    vm->tail_calls++;
    ClosureObj *nc = alloc_obj<ClosureObj>();
    nc->fn_id = e->target_fn_id;
    nc->ncaps = e->caps.len;
    if (e->caps.len > 0) {
        nc->caps = alloc_arr<Val>(e->caps.len);
        for (uint32_t i = 0; i < e->caps.len; i++) {
            nc->caps[i] = eval_val(vm, e->caps[i], locals, clos);
        }
    }
    vm->closure_allocs++;

    uint32_t nargs = e->args.len;
    for (uint32_t i = 0; i < nargs; i++) {
        vm->scratch[i] = eval_val(vm, e->args[i], locals, clos);
    }
    vm->regs[0] = Val{ValKind::Closure, 0, nc};
    for (uint32_t i = 0; i < nargs; i++) {
        vm->regs[1 + i] = vm->scratch[i];
    }
    const FlatFn &fn = vm->mod.fns[e->target_fn_id];
    [[clang::musttail]] return step_dispatch(vm, fn.body, vm->regs, nc);
}

static int32_t step_indirect_tail(CpsVm *vm, const FlatExpr *e, Val *locals, ClosureObj *clos) {
    vm->tail_calls++;
    Val fv = eval_val(vm, e->val, locals, clos);
    if (fv.kind != ValKind::Closure) __builtin_trap();
    ClosureObj *nc = static_cast<ClosureObj *>(fv.ptr);

    uint32_t nargs = e->args.len;
    for (uint32_t i = 0; i < nargs; i++) {
        vm->scratch[i] = eval_val(vm, e->args[i], locals, clos);
    }
    vm->regs[0] = fv;
    for (uint32_t i = 0; i < nargs; i++) {
        vm->regs[1 + i] = vm->scratch[i];
    }
    const FlatFn &fn = vm->mod.fns[nc->fn_id];
    [[clang::musttail]] return step_dispatch(vm, fn.body, vm->regs, nc);
}

static const StepFn DISPATCH_TBL[5] = {
    step_halt,
    step_letprim,
    step_if,
    step_direct_tail,
    step_indirect_tail,
};

static int32_t step_dispatch(CpsVm *vm, const FlatExpr *e, Val *locals, ClosureObj *clos) {
    StepFn fn = DISPATCH_TBL[static_cast<uint8_t>(e->kind)];
    [[clang::musttail]] return fn(vm, e, locals, clos);
}

VmResult run_cps_tailcall_vm(const FlatModule &mod) {
    CpsVm *vm = alloc_obj<CpsVm>();
    // Placement-init reference member via helper struct
    struct Holder {
        CpsVm vm;
        explicit Holder(const FlatModule &m) : vm{m, {}, {}, 0, 0, 0, 0} {}
    };
    (void)vm;
    Holder h(mod);
    int32_t res = step_dispatch(&h.vm, mod.main_body, h.vm.regs, nullptr);
    return VmResult{
        res,
        h.vm.tail_calls,
        h.vm.closure_allocs,
        h.vm.pair_allocs,
        h.vm.prim_steps,
    };
}

} // namespace scm
