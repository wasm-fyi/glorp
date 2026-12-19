#ifndef CLOSURE_IR_HPP
#define CLOSURE_IR_HPP

#include <stdint.h>
#include <stddef.h>

namespace cc {

enum class ExprKind : uint8_t {
    Lit = 0,
    Var,
    Lam,
    App,
    Let,
    LetRec,
    BinOp,
    IfZero
};

enum class BinOpKind : uint8_t {
    Add = 0,
    Sub = 1,
    Mul = 2
};

struct Expr {
    ExprKind kind;
    BinOpKind binop;
    bool is_tail;
    int32_t imm;       /* literal value or variable id */
    int32_t param;     /* parameter id for Lam / Let / LetRec */
    Expr* a;
    Expr* b;
    Expr* c;
};

struct EnvFieldDesc {
    uint32_t var_id;
    uint16_t field_idx;
    bool is_mutable;
};

struct GcEnvStructDesc {
    uint32_t struct_id;
    uint32_t n_fields;
    EnvFieldDesc fields[8];
};

enum class ClosedOpKind : uint8_t {
    Lit = 0,
    Arg = 1,
    GetEnv = 2,
    BinOp = 3,
    MkClosure = 4,
    CallRef = 5,
    ReturnCallRef = 6,
    IfZero = 7,
    Ret = 8
};

struct ClosedOp {
    ClosedOpKind kind;
    uint8_t subop;
    uint16_t idx;      /* fn_id / env_field / branch target */
    int32_t imm;
};

struct ClosedFn {
    uint32_t fn_id;
    uint32_t env_struct_id;
    uint32_t free_vars[8];
    uint32_t n_free;
    ClosedOp ops[32];
    uint32_t n_ops;
};

struct TypedFnTableEntry {
    uint32_t table_slot;
    uint32_t fn_id;
    uint32_t env_struct_id;
    uint32_t tail_call_count;
    uint32_t call_ref_count;
};

/* Flat closure descriptor read by gc_closure_rt.wat (32 bytes each):
 *   0: fn_id
 *   4: env_struct_id
 *   8: n_free
 *  12: op_offset (into flat ops array)
 *  16: n_ops
 *  20: free_vars[0..2] (packed or base)
 */
struct FlatClosedFn {
    uint32_t fn_id;
    uint32_t env_struct_id;
    uint32_t n_free;
    uint32_t op_offset;
    uint32_t n_ops;
    uint32_t table_slot;
    uint32_t flags;
    uint32_t reserved;
};

struct FlatClosedOp {
    uint32_t kind;
    uint32_t subop;
    uint32_t idx;
    int32_t  imm;
};

extern "C" {
__attribute__((import_module("gc_clos"), import_name("exec_closure_suite")))
uint64_t gc_exec_closure_suite(uint32_t fns_ptr, uint32_t n_fns,
                               uint32_t ops_ptr, uint32_t n_ops,
                               uint32_t seed);
}

uint32_t run_closure_conversion_pass();

} // namespace cc

#endif
