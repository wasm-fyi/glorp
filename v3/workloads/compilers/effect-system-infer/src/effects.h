#ifndef EFFECTS_H
#define EFFECTS_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    EFF_IO = 1,
    EFF_STATE = 2,
    EFF_EXN = 3,
    EFF_READER = 4,
    EFF_YIELD = 5,
    EFF_ASYNC = 6,
    EFF_TRACE = 7,
    EFF_CHOICE = 8
} EffectLabel;

typedef enum {
    PRIM_UNIT = 0,
    PRIM_INT = 1,
    PRIM_BOOL = 2,
    PRIM_STR = 3
} PrimType;

typedef enum {
    EXPR_LIT_INT = 0,
    EXPR_LIT_BOOL,
    EXPR_LIT_UNIT,
    EXPR_LIT_STR,
    EXPR_VAR,
    EXPR_LAM,
    EXPR_APP,
    EXPR_LET,
    EXPR_IF,
    EXPR_BINOP,
    EXPR_PERFORM,
    EXPR_HANDLE,
    EXPR_SEQ
} ExprKind;

typedef struct Expr Expr;

typedef struct {
    int eff_label;      /* EffectLabel */
    int op_id;          /* operation index within effect */
    char arg_name[16];
    char k_name[16];
    Expr *body;
} HandlerClause;

struct Expr {
    ExprKind kind;
    union {
        int32_t int_val;
        int bool_val;
        char name[16];
        struct {
            char param[16];
            Expr *body;
        } lam;
        struct {
            Expr *fn;
            Expr *arg;
        } app;
        struct {
            char name[16];
            Expr *rhs;
            Expr *body;
        } let;
        struct {
            Expr *cond;
            Expr *then_br;
            Expr *else_br;
        } if_expr;
        struct {
            int op;
            Expr *lhs;
            Expr *rhs;
        } binop;
        struct {
            int eff_label;
            int op_id;
            Expr *arg;
        } perform;
        struct {
            Expr *body;
            char ret_name[16];
            Expr *ret_body;
            HandlerClause clauses[4];
            int num_clauses;
        } handle;
        struct {
            Expr *first;
            Expr *second;
        } seq;
    } u;
};

/* WasmGC unification engine imports (implemented in src/gc_unify.wat) */
extern void gc_reset(void);
extern int32_t gc_ty_prim(int32_t prim_kind);
extern int32_t gc_ty_var(int32_t level);
extern int32_t gc_ty_arrow(int32_t param_ty, int32_t res_ty, int32_t eff_row);
extern int32_t gc_row_empty(void);
extern int32_t gc_row_var(int32_t level);
extern int32_t gc_row_ext(int32_t label, int32_t payload_ty, int32_t tail_row);
extern int32_t gc_unify_ty(int32_t t1, int32_t t2);
extern int32_t gc_unify_row(int32_t r1, int32_t r2);
extern int32_t gc_row_contains(int32_t row_id, int32_t label);
extern int32_t gc_hash_ty(int32_t ty_id);
extern int32_t gc_hash_row(int32_t row_id);
extern int32_t gc_node_count(void);
extern int32_t gc_unify_steps(void);
extern int32_t gc_serialize_ty(int32_t ty_id, uint8_t *out_buf, int32_t cap);

typedef struct {
    int eff_label;
    int op_id;
    PrimType arg_prim;
    PrimType res_prim;
    int poly_state; /* 1 if uses State<S> polymorphic parameter */
} EffOpSig;

typedef struct {
    EffOpSig ops[24];
    int num_ops;
} EffRegistry;

Expr *parse_effect_program(const char *src, const char **err_out);
int load_effect_registry_json(const char *json_str, EffRegistry *reg);
uint64_t infer_program_type(const Expr *prog, const EffRegistry *reg, int32_t *out_ty, int32_t *out_row, int *out_ok);

#endif
