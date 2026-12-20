#ifndef AST_H
#define AST_H

#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define MAX_FREE_VARS 16
#define MAX_CTORS 128
#define MAX_SIG_CLASSES 8
#define MAX_EVAL_STEPS 200000

typedef enum {
    HO_INT = 1,
    HO_BOOL,
    HO_VAR,
    HO_LAM,
    HO_APP,
    HO_LET,
    HO_LETREC,
    HO_IF,
    HO_BINOP,
    HO_PAIR,
    HO_FST,
    HO_SND
} HoKind;

typedef enum {
    BIN_ADD = 1,
    BIN_SUB,
    BIN_MUL,
    BIN_EQ,
    BIN_LT
} BinOp;

typedef struct HoExpr HoExpr;
struct HoExpr {
    HoKind kind;
    int32_t id;
    int32_t sig_hint;
    int64_t ival;
    int32_t sym;
    BinOp bop;
    HoExpr *a;
    HoExpr *b;
    HoExpr *c;
};

typedef enum {
    FO_INT = 1,
    FO_BOOL,
    FO_VAR,
    FO_ENV_FIELD,
    FO_CTOR,
    FO_APPLY,
    FO_LET,
    FO_LETREC,
    FO_IF,
    FO_BINOP,
    FO_PAIR,
    FO_FST,
    FO_SND
} FoKind;

typedef struct FoExpr FoExpr;
struct FoExpr {
    FoKind kind;
    int32_t id;
    int32_t tag_or_sig;
    int32_t field_idx;
    int64_t ival;
    int32_t sym;
    BinOp bop;
    FoExpr *a;
    FoExpr *b;
    FoExpr *c;
    FoExpr **fields;
    int32_t n_fields;
};

typedef struct {
    int32_t tag_id;
    int32_t sig_class;
    int32_t param_sym;
    int32_t free_syms[MAX_FREE_VARS];
    int32_t n_free;
    HoExpr *ho_lam;
    FoExpr *fo_body;
} ClosureCtor;

typedef struct {
    int32_t sig_class;
    int32_t ctor_tags[MAX_CTORS];
    int32_t n_ctors;
} ApplyDispatcher;

typedef struct {
    ClosureCtor ctors[MAX_CTORS];
    int32_t n_ctors;
    ApplyDispatcher dispatchers[MAX_SIG_CLASSES];
    int32_t n_dispatchers;
    int32_t next_fo_id;
} CtorRegistry;

typedef struct {
    HoExpr *root;
    int32_t name_id;
} HoProgram;

HoExpr *mk_int(int64_t v);
HoExpr *mk_bool(bool b);
HoExpr *mk_var(int32_t sym);
HoExpr *mk_lam(int32_t param, int32_t sig_hint, HoExpr *body);
HoExpr *mk_app(int32_t sig_hint, HoExpr *fn, HoExpr *arg);
HoExpr *mk_let(int32_t sym, HoExpr *val, HoExpr *body);
HoExpr *mk_letrec(int32_t sym, HoExpr *val, HoExpr *body);
HoExpr *mk_if(HoExpr *cond, HoExpr *t, HoExpr *e);
HoExpr *mk_binop(BinOp op, HoExpr *l, HoExpr *r);
HoExpr *mk_pair(HoExpr *l, HoExpr *r);
HoExpr *mk_fst(HoExpr *p);
HoExpr *mk_snd(HoExpr *p);

int32_t build_ho_program_suite(HoProgram *out, int32_t max_progs);

void analyze_closures(HoExpr *root, CtorRegistry *reg);
FoExpr *defunctionalize_program(HoExpr *root, CtorRegistry *reg);

int64_t eval_ho_program(HoExpr *root, bool *ok);
int64_t eval_fo_program(FoExpr *root, CtorRegistry *reg, bool *ok);

#endif
