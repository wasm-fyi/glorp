#pragma once

#include "cps.hpp"

namespace scm {

struct FlatVal;
struct FlatExpr;

enum class FlatValKind : uint8_t {
    Int,
    Bool,
    Nil,
    Local,
    EnvSlot,
    MakeClosure,
};

struct FlatVal {
    FlatValKind kind;
    int32_t ival;
    uint32_t slot;      // local idx or env capture idx
    uint32_t fn_id;     // closure fn_id for EnvSlot or MakeClosure
    Vec<FlatVal> caps;  // captured values for MakeClosure
};

enum class FlatExprKind : uint8_t {
    Halt,
    LetPrim,
    If,
    DirectTailCall,   // known fn_id -> Wasm `return_call`
    IndirectTailCall, // runtime closure -> Wasm `return_call_ref`
};

struct FlatExpr {
    FlatExprKind kind;
    uint32_t dst_local;
    PrimOp prim;
    uint32_t target_fn_id; // for DirectTailCall
    FlatVal val;           // Halt value, If cond, or IndirectTailCall callee
    Vec<FlatVal> caps;     // for DirectTailCall closure construction
    Vec<FlatVal> args;     // LetPrim / Call args
    FlatExpr *next;        // LetPrim next / If then
    FlatExpr *else_br;     // If else
};

struct FlatFn {
    uint32_t fn_id;
    uint32_t arity;
    uint32_t num_captures;
    uint32_t num_locals;
    FlatExpr *body;
};

struct FlatModule {
    Vec<FlatFn> fns;
    Vec<uint32_t> used_arities;
    uint32_t main_num_locals = 0;
    FlatExpr *main_body = nullptr;
    uint32_t direct_tail_calls = 0;
    uint32_t indirect_tail_calls = 0;
    uint32_t closure_allocs = 0;
};

FlatModule closure_convert_cps(CpsExpr *root);

} // namespace scm
