#include "ast.h"

static uint64_t hash_fo_expr(const FoExpr *e, uint64_t h) {
    if (!e) return h;
    h = glorp_fnv1a64_u64(h, (uint64_t)e->kind);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)e->tag_or_sig);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)e->field_idx);
    h = glorp_fnv1a64_u64(h, (uint64_t)e->ival);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)e->sym);
    h = hash_fo_expr(e->a, h);
    h = hash_fo_expr(e->b, h);
    h = hash_fo_expr(e->c, h);
    for (int32_t i = 0; i < e->n_fields; i++) {
        h = hash_fo_expr(e->fields[i], h);
    }
    return h;
}

static uint64_t hash_registry(const CtorRegistry *reg, uint64_t h) {
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)reg->n_ctors);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)reg->n_dispatchers);
    for (int32_t i = 0; i < reg->n_ctors; i++) {
        const ClosureCtor *c = &reg->ctors[i];
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)c->tag_id);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)c->sig_class);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)c->n_free);
        for (int32_t j = 0; j < c->n_free; j++) {
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)c->free_syms[j]);
        }
        h = hash_fo_expr(c->fo_body, h);
    }
    for (int32_t i = 0; i < reg->n_dispatchers; i++) {
        const ApplyDispatcher *d = &reg->dispatchers[i];
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)d->sig_class);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)d->n_ctors);
        for (int32_t j = 0; j < d->n_ctors; j++) {
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)d->ctor_tags[j]);
        }
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    HoProgram progs[12];
    int32_t count = build_ho_program_suite(progs, 12);

    uint64_t h = glorp_fnv1a64_init();
    CtorRegistry reg;

    for (int32_t i = 0; i < count; i++) {
        analyze_closures(progs[i].root, &reg);
        FoExpr *fo_root = defunctionalize_program(progs[i].root, &reg);

        bool ok_ho = false;
        bool ok_fo = false;
        int64_t v_ho = eval_ho_program(progs[i].root, &ok_ho);
        int64_t v_fo = eval_fo_program(fo_root, &reg, &ok_fo);

        if (!ok_ho || !ok_fo || v_ho != v_fo) {
            __builtin_trap();
        }

        h = glorp_fnv1a64_u64(h, (uint64_t)progs[i].name_id);
        h = glorp_fnv1a64_u64(h, (uint64_t)v_fo);
        h = hash_fo_expr(fo_root, h);
        h = hash_registry(&reg, h);
    }

    return h;
}
