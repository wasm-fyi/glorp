#pragma once

#include "arena.hpp"

namespace scm {

enum class TokKind : uint8_t {
    LParen,
    RParen,
    Quote,
    Dot,
    Int,
    Bool,
    Sym,
    Eof,
};

struct Token {
    TokKind kind;
    int32_t ival;
    SymId sym;
    uint32_t pos;
};

Vec<Token> lex_scheme(const char *src, SymTable &syms);

enum class SExprKind : uint8_t {
    Int,
    Bool,
    Nil,
    Sym,
    Pair,
};

struct SExpr {
    SExprKind kind;
    int32_t ival;
    SymId sym;
    SExpr *car;
    SExpr *cdr;
};

Vec<SExpr *> parse_scheme(const Vec<Token> &toks, SymTable &syms);

// Core Scheme AST after R5RS macro/derived-form expansion
enum class PrimOp : uint8_t {
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Eq,
    Lt,
    Le,
    Gt,
    Ge,
    ZeroP,
    Not,
    Cons,
    Car,
    Cdr,
    NullP,
    PairP,
    NumP,
    EqP,
    MakeBox,
    Unbox,
    SetBox,
};

enum class CoreKind : uint8_t {
    Int,
    Bool,
    Nil,
    Var,
    Lambda,
    If,
    App,
    Prim,
    CallCC,
    Begin,
    LetRec,
};

struct CoreExpr {
    CoreKind kind;
    int32_t ival;
    SymId sym;
    PrimOp prim;
    Vec<SymId> params;
    Vec<CoreExpr *> args;
    CoreExpr *a; // cond / fn / body
    CoreExpr *b; // then / rhs
    CoreExpr *c; // else
};

CoreExpr *expand_program(const Vec<SExpr *> &forms, SymTable &syms);

} // namespace scm
