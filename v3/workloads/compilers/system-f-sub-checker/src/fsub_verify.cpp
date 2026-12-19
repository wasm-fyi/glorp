#include "fsub_ast.hpp"
#include "xxhash.h"

namespace fsub {

static void write_ty(const Ty* t, int32_t* buf, uint32_t& pos, uint32_t cap) {
    if (!t || pos + 4 >= cap) return;
    buf[pos++] = static_cast<int32_t>(t->tag);
    switch (t->tag) {
        case TY_TOP:
        case TY_INT:
            break;
        case TY_VAR:
            buf[pos++] = t->idx;
            break;
        case TY_ARR:
        case TY_ALL:
            write_ty(t->a, buf, pos, cap);
            write_ty(t->b, buf, pos, cap);
            break;
        case TY_RCD:
            buf[pos++] = static_cast<int32_t>(t->n_fields);
            for (uint32_t i = 0; i < t->n_fields; i++) {
                buf[pos++] = t->fields[i].label;
                write_ty(t->fields[i].ty, buf, pos, cap);
            }
            break;
    }
}

static void write_tm(const Tm* m, int32_t* buf, uint32_t& pos, uint32_t cap) {
    if (!m || pos + 4 >= cap) return;
    buf[pos++] = static_cast<int32_t>(m->tag);
    switch (m->tag) {
        case TM_VAR:
        case TM_LIT:
            buf[pos++] = m->val;
            break;
        case TM_ABS:
        case TM_TABS:
            write_ty(m->ty, buf, pos, cap);
            write_tm(m->a, buf, pos, cap);
            break;
        case TM_APP:
            write_tm(m->a, buf, pos, cap);
            write_tm(m->b, buf, pos, cap);
            break;
        case TM_TAPP:
            write_tm(m->a, buf, pos, cap);
            write_ty(m->ty, buf, pos, cap);
            break;
        case TM_RCD:
            buf[pos++] = static_cast<int32_t>(m->n_fields);
            for (uint32_t i = 0; i < m->n_fields; i++) {
                buf[pos++] = m->fields[i].label;
                write_tm(m->fields[i].tm, buf, pos, cap);
            }
            break;
        case TM_PROJ:
            write_tm(m->a, buf, pos, cap);
            buf[pos++] = m->val;
            break;
    }
}

uint32_t serialize_case(const ProgramCase& pc, int32_t* buf, uint32_t cap) {
    uint32_t pos = 0;
    write_tm(pc.term, buf, pos, cap);
    for (uint32_t i = 0; i < pc.n_sub; i++) {
        write_ty(pc.sub_lhs[i], buf, pos, cap);
        write_ty(pc.sub_rhs[i], buf, pos, cap);
    }
    return pos;
}

static uint64_t hash_ty_ast(const Ty* t, uint64_t acc) {
    if (!t) return acc;
    uint32_t words[2] = {static_cast<uint32_t>(t->tag), static_cast<uint32_t>(t->idx)};
    acc ^= XXH64(words, sizeof(words), acc);
    if (t->tag == TY_ARR || t->tag == TY_ALL) {
        acc = hash_ty_ast(t->a, acc);
        acc = hash_ty_ast(t->b, acc);
    } else if (t->tag == TY_RCD) {
        for (uint32_t i = 0; i < t->n_fields; i++) {
            uint32_t lbl = static_cast<uint32_t>(t->fields[i].label);
            acc ^= XXH64(&lbl, sizeof(lbl), acc);
            acc = hash_ty_ast(t->fields[i].ty, acc);
        }
    }
    return acc;
}

static uint64_t hash_tm_ast(const Tm* m, uint64_t acc) {
    if (!m) return acc;
    uint32_t words[2] = {static_cast<uint32_t>(m->tag), static_cast<uint32_t>(m->val)};
    acc ^= XXH64(words, sizeof(words), acc);
    if (m->ty) acc = hash_ty_ast(m->ty, acc);
    if (m->a) acc = hash_tm_ast(m->a, acc);
    if (m->b) acc = hash_tm_ast(m->b, acc);
    if (m->tag == TM_RCD) {
        for (uint32_t i = 0; i < m->n_fields; i++) {
            uint32_t lbl = static_cast<uint32_t>(m->fields[i].label);
            acc ^= XXH64(&lbl, sizeof(lbl), acc);
            acc = hash_tm_ast(m->fields[i].tm, acc);
        }
    }
    return acc;
}

uint64_t verify_fsub_reference(const ProgramCase* cases, uint32_t n_cases) {
    uint64_t h = 0x517cc1b727220a95ULL;
    for (uint32_t i = 0; i < n_cases; i++) {
        h = hash_tm_ast(cases[i].term, h);
        for (uint32_t q = 0; q < cases[i].n_sub; q++) {
            h = hash_ty_ast(cases[i].sub_lhs[q], h);
            h = hash_ty_ast(cases[i].sub_rhs[q], h);
        }
    }
    return h;
}

} // namespace fsub
