#ifndef GRADUAL_IR_HPP
#define GRADUAL_IR_HPP

#include <stdint.h>
#include <stddef.h>

enum GTypeKind : uint8_t {
    GT_DYN = 0,
    GT_INT = 1,
    GT_BOOL = 2,
    GT_PAIR = 3,
    GT_FN = 4
};

struct GType {
    GTypeKind kind;
    const GType *a;
    const GType *b;
};

enum GExprKind : uint8_t {
    GE_INT = 0,
    GE_BOOL,
    GE_VAR,
    GE_LAM,
    GE_APP,
    GE_PAIR,
    GE_FST,
    GE_ADD,
    GE_CAST
};

struct GExpr {
    GExprKind kind;
    int32_t imm;
    int32_t blame_pos;
    int32_t blame_neg;
    const GType *ty;
    const GType *src_ty;
    const GType *dst_ty;
    GExpr *lhs;
    GExpr *rhs;
};

struct CastRule {
    uint8_t src_kind;
    uint8_t dst_kind;
    uint8_t flip_polarity;
    uint8_t pad;
    int32_t pos_label;
    int32_t neg_label;
    int32_t dom_rule;
    int32_t cod_rule;
};

struct CastPlan {
    CastRule rules[128];
    int32_t num_rules;
    int32_t casts_inserted;
    int32_t casts_elided;
    int32_t ho_wrappers;
};

bool is_consistent(const GType *a, const GType *b);
GExpr *insert_blame_casts(GExpr *e, const GType *expected, int32_t pos_lbl, int32_t neg_lbl, CastPlan *plan);

extern "C" {
void gc_blame_reset(void);
int32_t gc_make_int(int32_t v);
int32_t gc_make_bool(int32_t b);
int32_t gc_make_pair(int32_t fst_id, int32_t snd_id);
int32_t gc_make_fn(int32_t op_kind);
int32_t gc_apply_cast(int32_t val_id, const CastRule *rules, int32_t rule_idx);
int32_t gc_call_wrapped(int32_t fn_id, int32_t arg_id, const CastRule *rules);
int32_t gc_last_blame_label(void);
int32_t gc_cast_checks_count(void);
}

#endif
