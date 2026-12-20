#pragma once

#include "arena.hpp"
#include "value.hpp"

namespace rego {

enum class TermKind : uint8_t {
    Lit = 0,
    Var,
    Ref,
    ArrayLit,
    ObjectLit,
    SetLit,
    Call
};

struct Term;

struct TermObjPair {
    Term *key;
    Term *val;
};

struct Term {
    TermKind kind = TermKind::Lit;
    const Value *lit = nullptr;
    uint16_t var_id = 0;
    bool is_wildcard = false;
    StrView name; // variable name, root name (input/data/rule), or builtin name
    Term *ref_base = nullptr;
    Slice<Term *> ref_path;
    Slice<Term *> args;
    Slice<TermObjPair> obj_pairs;
};

enum class CmpOp : uint8_t {
    Eq = 0,
    Ne,
    Lt,
    Le,
    Gt,
    Ge,
    In
};

enum class StmtKind : uint8_t {
    Term = 0,
    Unify,
    Assign,
    Compare,
    SomeIn,
    Not
};

struct Stmt {
    StmtKind kind = StmtKind::Term;
    CmpOp cmp_op = CmpOp::Eq;
    Term *lhs = nullptr;
    Term *rhs = nullptr;
    // For SomeIn: some [key_var,] val_var in rhs
    int32_t some_key_var = -1;
    int32_t some_val_var = -1;
    // For Not: negated inner statement
    Stmt *negated = nullptr;
};

enum class RuleKind : uint8_t {
    Complete = 0,
    PartialSet,
    PartialObject
};

struct Rule {
    uint32_t id = 0;
    StrView head_name;
    RuleKind kind = RuleKind::Complete;
    Term *key_term = nullptr;   // for PartialSet (contains key) or PartialObject ([key])
    Term *val_term = nullptr;   // for Complete or PartialObject
    Slice<Stmt *> body;
    uint16_t num_vars = 0;
    Slice<StrView> var_names;
};

struct DefaultDecl {
    StrView head_name;
    const Value *val;
};

struct PolicyModule {
    StrView package_name;
    Slice<Rule> rules;
    Slice<DefaultDecl> defaults;
};

} // namespace rego
