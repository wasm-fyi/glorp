#pragma once

#include "sexpr.hpp"

namespace scm {

struct CpsExpr;

enum class CpsAtomKind : uint8_t {
    Int,
    Bool,
    Nil,
    Var,
    Lam,
};

struct CpsAtom {
    CpsAtomKind kind;
    int32_t ival;
    SymId sym;
    Vec<SymId> params;
    CpsExpr *body;
};

enum class CpsExprKind : uint8_t {
    Halt,
    LetPrim,
    If,
    App,
};

struct CpsExpr {
    CpsExprKind kind;
    SymId dst;
    PrimOp prim;
    CpsAtom atom;         // Halt value, If cond, or App callee
    Vec<CpsAtom> args;    // LetPrim args or App args
    CpsExpr *next;        // LetPrim continuation / If then_br
    CpsExpr *else_br;     // If else_br
};

struct CpsStats {
    uint32_t nodes = 0;
    uint32_t lambdas = 0;
    uint32_t tail_apps = 0;
    uint32_t folded_prims = 0;
    uint32_t beta_reduced = 0;
};

CpsExpr *cps_convert(CoreExpr *expr, SymTable &syms);
CpsExpr *cps_optimize(CpsExpr *expr, CpsStats &stats);

} // namespace scm
