#include "gradual_ir.hpp"
#include "glorp_shim.h"

static bool same_type(const GType *a, const GType *b) {
    if (a == b) return true;
    if (!a || !b || a->kind != b->kind) return false;
    if (a->kind == GT_PAIR || a->kind == GT_FN) {
        return same_type(a->a, b->a) && same_type(a->b, b->b);
    }
    return true;
}

bool is_consistent(const GType *a, const GType *b) {
    if (!a || !b) return false;
    if (a->kind == GT_DYN || b->kind == GT_DYN) return true;
    if (a->kind != b->kind) return false;
    if (a->kind == GT_PAIR || a->kind == GT_FN) {
        return is_consistent(a->a, b->a) && is_consistent(a->b, b->b);
    }
    return true;
}

static int32_t emit_cast_rule(const GType *src, const GType *dst, int32_t pos_lbl, int32_t neg_lbl,
                              uint8_t flipped, CastPlan *plan) {
    if (same_type(src, dst)) {
        plan->casts_elided++;
        return -1;
    }
    if (plan->num_rules >= 128) return -1;
    int32_t idx = plan->num_rules++;
    CastRule *r = &plan->rules[idx];
    r->src_kind = static_cast<uint8_t>(src->kind);
    r->dst_kind = static_cast<uint8_t>(dst->kind);
    r->flip_polarity = flipped;
    r->pad = 0;
    r->pos_label = pos_lbl;
    r->neg_label = neg_lbl;
    r->dom_rule = -1;
    r->cod_rule = -1;

    static const GType dyn_ty{GT_DYN, nullptr, nullptr};
    if (dst->kind == GT_FN) {
        const GType *s_dom = (src->kind == GT_FN) ? src->a : &dyn_ty;
        const GType *s_cod = (src->kind == GT_FN) ? src->b : &dyn_ty;
        /* Contravariant domain flips (+pos, -neg) -> (-neg, +pos) */
        r->dom_rule = emit_cast_rule(dst->a, s_dom, neg_lbl, pos_lbl, 1u ^ flipped, plan);
        r->cod_rule = emit_cast_rule(s_cod, dst->b, pos_lbl, neg_lbl, flipped, plan);
        plan->ho_wrappers++;
    } else if (dst->kind == GT_PAIR) {
        const GType *s_fst = (src->kind == GT_PAIR) ? src->a : &dyn_ty;
        const GType *s_snd = (src->kind == GT_PAIR) ? src->b : &dyn_ty;
        r->dom_rule = emit_cast_rule(s_fst, dst->a, pos_lbl, neg_lbl, flipped, plan);
        r->cod_rule = emit_cast_rule(s_snd, dst->b, pos_lbl, neg_lbl, flipped, plan);
    }
    plan->casts_inserted++;
    return idx;
}

GExpr *insert_blame_casts(GExpr *e, const GType *expected, int32_t pos_lbl, int32_t neg_lbl, CastPlan *plan) {
    if (!e) return nullptr;
    if (e->lhs) e->lhs = insert_blame_casts(e->lhs, e->lhs->ty ? e->lhs->ty : expected, pos_lbl, neg_lbl, plan);
    if (e->rhs) e->rhs = insert_blame_casts(e->rhs, e->rhs->ty ? e->rhs->ty : expected, pos_lbl, neg_lbl, plan);

    if (e->ty && expected && !same_type(e->ty, expected)) {
        int32_t rid = emit_cast_rule(e->ty, expected, pos_lbl, neg_lbl, 0, plan);
        if (rid >= 0) {
            GExpr *c = static_cast<GExpr *>(glorp_calloc(1, sizeof(GExpr)));
            c->kind = GE_CAST;
            c->imm = rid;
            c->blame_pos = pos_lbl;
            c->blame_neg = neg_lbl;
            c->src_ty = e->ty;
            c->dst_ty = expected;
            c->ty = expected;
            c->lhs = e;
            return c;
        }
    }
    return e;
}
