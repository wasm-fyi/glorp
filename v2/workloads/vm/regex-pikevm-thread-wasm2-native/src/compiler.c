#include "pikevm.h"

typedef struct {
    const char *p;
    RegexProg  *prog;
    uint32_t    next_group;
    int         error;
} Parser;

static uint32_t emit_inst(Parser *ps, Opcode op) {
    RegexProg *pr = ps->prog;
    if (pr->len >= pr->cap) {
        pr->cap = pr->cap ? pr->cap * 2 : 64;
        pr->insts = (Inst *)glorp_realloc(pr->insts, pr->cap * sizeof(Inst));
    }
    uint32_t idx = pr->len++;
    Inst *in = &pr->insts[idx];
    for (size_t i = 0; i < sizeof(Inst); i++) ((uint8_t *)in)[i] = 0;
    in->op = (uint8_t)op;
    return idx;
}

static void set_bit(uint32_t bm[8], uint8_t c) {
    bm[c >> 5] |= (1u << (c & 31));
}

static void add_shorthand(uint32_t bm[8], char esc) {
    switch (esc) {
    case 'd':
        for (uint8_t c = '0'; c <= '9'; c++) set_bit(bm, c);
        break;
    case 'D':
        for (int c = 0; c < 256; c++) if (c < '0' || c > '9') set_bit(bm, (uint8_t)c);
        break;
    case 'w':
        for (uint8_t c = 'a'; c <= 'z'; c++) set_bit(bm, c);
        for (uint8_t c = 'A'; c <= 'Z'; c++) set_bit(bm, c);
        for (uint8_t c = '0'; c <= '9'; c++) set_bit(bm, c);
        set_bit(bm, '_');
        break;
    case 'W':
        for (int c = 0; c < 256; c++) {
            int w = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
            if (!w) set_bit(bm, (uint8_t)c);
        }
        break;
    case 's':
        set_bit(bm, ' '); set_bit(bm, '\t'); set_bit(bm, '\n'); set_bit(bm, '\r');
        break;
    case 'S':
        for (int c = 0; c < 256; c++) {
            if (c != ' ' && c != '\t' && c != '\n' && c != '\r') set_bit(bm, (uint8_t)c);
        }
        break;
    default:
        set_bit(bm, (uint8_t)esc);
        break;
    }
}

typedef struct {
    uint32_t start;
    uint32_t end; /* inclusive placeholder: last instruction is end-1, or we use contiguous bytecode blocks! */
} Frag;

/* Contiguous bytecode emitter: every subexpression emits into prog->insts[start .. prog->len) */
static void parse_alt(Parser *ps);

static void parse_class(Parser *ps) {
    ps->p++; /* skip '[' */
    uint32_t bm[8] = {0};
    int negate = 0;
    if (*ps->p == '^') {
        negate = 1;
        ps->p++;
    }
    int first = 1;
    while (*ps->p && (*ps->p != ']' || first)) {
        first = 0;
        uint8_t c1;
        if (*ps->p == '\\' && ps->p[1]) {
            ps->p++;
            char esc = *ps->p++;
            if (esc == 'd' || esc == 'D' || esc == 'w' || esc == 'W' || esc == 's' || esc == 'S') {
                add_shorthand(bm, esc);
                continue;
            }
            c1 = (esc == 'n') ? '\n' : (esc == 't') ? '\t' : (esc == 'r') ? '\r' : (uint8_t)esc;
        } else {
            c1 = (uint8_t)*ps->p++;
        }
        if (ps->p[0] == '-' && ps->p[1] && ps->p[1] != ']') {
            ps->p++;
            uint8_t c2 = (uint8_t)*ps->p++;
            if (c2 == '\\' && *ps->p) c2 = (uint8_t)*ps->p++;
            uint8_t lo = c1 < c2 ? c1 : c2;
            uint8_t hi = c1 < c2 ? c2 : c1;
            for (int c = lo; c <= hi; c++) set_bit(bm, (uint8_t)c);
        } else {
            set_bit(bm, c1);
        }
    }
    if (*ps->p == ']') ps->p++;
    else { ps->error = 1; return; }

    if (negate) {
        for (int i = 0; i < 8; i++) bm[i] = ~bm[i];
    }
    uint32_t idx = emit_inst(ps, OP_CLASS);
    for (int i = 0; i < 8; i++) ps->prog->insts[idx].cclass[i] = bm[i];
}

static void shift_insts(Parser *ps, uint32_t from, uint32_t delta) {
    RegexProg *pr = ps->prog;
    while (pr->len + delta > pr->cap) {
        pr->cap = pr->cap ? pr->cap * 2 : 64;
        pr->insts = (Inst *)glorp_realloc(pr->insts, pr->cap * sizeof(Inst));
    }
    for (uint32_t i = pr->len; i > from; i--) {
        pr->insts[i - 1 + delta] = pr->insts[i - 1];
        Inst *in = &pr->insts[i - 1 + delta];
        if (in->op == OP_JMP || in->op == OP_SPLIT) {
            if (in->x >= from) in->x += delta;
            if (in->op == OP_SPLIT && in->y >= from) in->y += delta;
        }
    }
    pr->len += delta;
}

static void parse_atom(Parser *ps) {
    char c = *ps->p;
    if (c == '(') {
        ps->p++;
        int capturing = 1;
        uint32_t grp = 0;
        if (ps->p[0] == '?' && ps->p[1] == ':') {
            capturing = 0;
            ps->p += 2;
        } else {
            grp = ps->next_group++;
            if (grp >= MAX_CAPS) capturing = 0;
        }
        if (capturing) {
            uint32_t s = emit_inst(ps, OP_SAVE);
            ps->prog->insts[s].slot = (uint16_t)(grp * 2);
        }
        parse_alt(ps);
        if (*ps->p == ')') ps->p++;
        else ps->error = 1;
        if (capturing) {
            uint32_t e = emit_inst(ps, OP_SAVE);
            ps->prog->insts[e].slot = (uint16_t)(grp * 2 + 1);
        }
    } else if (c == '[') {
        parse_class(ps);
    } else if (c == '.') {
        ps->p++;
        emit_inst(ps, OP_ANY);
    } else if (c == '^') {
        ps->p++;
        emit_inst(ps, OP_BOL);
    } else if (c == '$') {
        ps->p++;
        emit_inst(ps, OP_EOL);
    } else if (c == '\\' && ps->p[1]) {
        ps->p++;
        char esc = *ps->p++;
        if (esc == 'd' || esc == 'D' || esc == 'w' || esc == 'W' || esc == 's' || esc == 'S') {
            uint32_t idx = emit_inst(ps, OP_CLASS);
            add_shorthand(ps->prog->insts[idx].cclass, esc);
        } else {
            uint8_t lit = (esc == 'n') ? '\n' : (esc == 't') ? '\t' : (esc == 'r') ? '\r' : (uint8_t)esc;
            uint32_t idx = emit_inst(ps, OP_CHAR);
            ps->prog->insts[idx].ch = lit;
        }
    } else {
        ps->p++;
        uint32_t idx = emit_inst(ps, OP_CHAR);
        ps->prog->insts[idx].ch = (uint8_t)c;
    }
}

static void parse_piece(Parser *ps) {
    uint32_t start = ps->prog->len;
    parse_atom(ps);
    if (ps->error) return;
    uint32_t atom_len = ps->prog->len - start;

    for (;;) {
        char q = *ps->p;
        if (q == '*' || q == '+' || q == '?') {
            ps->p++;
            int lazy = 0;
            if (*ps->p == '?') { lazy = 1; ps->p++; }

            if (q == '*') {
                /* SPLIT (body, after) ; body ; JMP split */
                shift_insts(ps, start, 1);
                uint32_t jmp = emit_inst(ps, OP_JMP);
                ps->prog->insts[jmp].x = start;
                uint32_t after = ps->prog->len;
                ps->prog->insts[start].op = OP_SPLIT;
                ps->prog->insts[start].x = lazy ? after : (start + 1);
                ps->prog->insts[start].y = lazy ? (start + 1) : after;
            } else if (q == '+') {
                /* body ; SPLIT (body, after) */
                uint32_t sp = emit_inst(ps, OP_SPLIT);
                uint32_t after = ps->prog->len;
                ps->prog->insts[sp].x = lazy ? after : start;
                ps->prog->insts[sp].y = lazy ? start : after;
            } else { /* '?' */
                /* SPLIT (body, after) ; body */
                shift_insts(ps, start, 1);
                uint32_t after = ps->prog->len;
                ps->prog->insts[start].op = OP_SPLIT;
                ps->prog->insts[start].x = lazy ? after : (start + 1);
                ps->prog->insts[start].y = lazy ? (start + 1) : after;
            }
            atom_len = ps->prog->len - start;
        } else if (q == '{') {
            /* Parse {m,n} bounded repetition */
            const char *save_p = ps->p;
            ps->p++;
            uint32_t m = 0, n = 0;
            int has_comma = 0, unbounded = 0;
            if (*ps->p < '0' || *ps->p > '9') { ps->p = save_p; break; }
            while (*ps->p >= '0' && *ps->p <= '9') { m = m * 10 + (uint32_t)(*ps->p++ - '0'); }
            if (*ps->p == ',') {
                has_comma = 1;
                ps->p++;
                if (*ps->p == '}') unbounded = 1;
                else {
                    while (*ps->p >= '0' && *ps->p <= '9') { n = n * 10 + (uint32_t)(*ps->p++ - '0'); }
                }
            } else {
                n = m;
            }
            if (*ps->p != '}' || m > 32 || (!unbounded && n > 32)) { ps->p = save_p; break; }
            ps->p++;

            /* Snapshot the atom [start, start + atom_len) */
            Inst *snap = (Inst *)glorp_malloc(atom_len * sizeof(Inst));
            for (uint32_t i = 0; i < atom_len; i++) snap[i] = ps->prog->insts[start + i];
            /* Rewind */
            ps->prog->len = start;

            /* Emit m mandatory copies */
            for (uint32_t rep = 0; rep < m; rep++) {
                uint32_t base = ps->prog->len;
                for (uint32_t i = 0; i < atom_len; i++) {
                    uint32_t dst = emit_inst(ps, OP_CHAR);
                    ps->prog->insts[dst] = snap[i];
                    if (ps->prog->insts[dst].op == OP_JMP || ps->prog->insts[dst].op == OP_SPLIT) {
                        ps->prog->insts[dst].x = base + (snap[i].x - start);
                        if (ps->prog->insts[dst].op == OP_SPLIT) {
                            ps->prog->insts[dst].y = base + (snap[i].y - start);
                        }
                    }
                }
            }
            if (has_comma && unbounded) {
                uint32_t sp = emit_inst(ps, OP_SPLIT);
                uint32_t body = ps->prog->len;
                for (uint32_t i = 0; i < atom_len; i++) {
                    uint32_t dst = emit_inst(ps, OP_CHAR);
                    ps->prog->insts[dst] = snap[i];
                    if (ps->prog->insts[dst].op == OP_JMP || ps->prog->insts[dst].op == OP_SPLIT) {
                        ps->prog->insts[dst].x = body + (snap[i].x - start);
                        if (ps->prog->insts[dst].op == OP_SPLIT) {
                            ps->prog->insts[dst].y = body + (snap[i].y - start);
                        }
                    }
                }
                uint32_t jmp = emit_inst(ps, OP_JMP);
                ps->prog->insts[jmp].x = sp;
                ps->prog->insts[sp].x = body;
                ps->prog->insts[sp].y = ps->prog->len;
            } else if (has_comma && n > m) {
                for (uint32_t rep = m; rep < n; rep++) {
                    uint32_t sp = emit_inst(ps, OP_SPLIT);
                    uint32_t body = ps->prog->len;
                    for (uint32_t i = 0; i < atom_len; i++) {
                        uint32_t dst = emit_inst(ps, OP_CHAR);
                        ps->prog->insts[dst] = snap[i];
                        if (ps->prog->insts[dst].op == OP_JMP || ps->prog->insts[dst].op == OP_SPLIT) {
                            ps->prog->insts[dst].x = body + (snap[i].x - start);
                            if (ps->prog->insts[dst].op == OP_SPLIT) {
                                ps->prog->insts[dst].y = body + (snap[i].y - start);
                            }
                        }
                    }
                    ps->prog->insts[sp].x = body;
                    ps->prog->insts[sp].y = ps->prog->len;
                }
            }
            glorp_free(snap);
            atom_len = ps->prog->len - start;
        } else {
            break;
        }
    }
}

static void parse_seq(Parser *ps) {
    while (*ps->p && *ps->p != '|' && *ps->p != ')') {
        parse_piece(ps);
        if (ps->error) return;
    }
}

static void parse_alt(Parser *ps) {
    uint32_t start = ps->prog->len;
    parse_seq(ps);
    if (ps->error) return;

    if (*ps->p != '|') return;

    /* Transform [start..len) into SPLIT -> alt1 | alt2 ... with JMPs at end */
    uint32_t jmp_patches[64];
    uint32_t njmp = 0;

    while (*ps->p == '|') {
        ps->p++;
        shift_insts(ps, start, 1);
        uint32_t jmp = emit_inst(ps, OP_JMP);
        if (njmp < 64) jmp_patches[njmp++] = jmp;
        uint32_t alt2_start = ps->prog->len;
        ps->prog->insts[start].op = OP_SPLIT;
        ps->prog->insts[start].x = start + 1;
        ps->prog->insts[start].y = alt2_start;

        start = alt2_start;
        parse_seq(ps);
        if (ps->error) return;
    }

    uint32_t end_pc = ps->prog->len;
    for (uint32_t i = 0; i < njmp; i++) {
        ps->prog->insts[jmp_patches[i]].x = end_pc;
    }
}

RegexProg *regex_compile(const char *pattern) {
    RegexProg *pr = (RegexProg *)glorp_calloc(1, sizeof(RegexProg));
    Parser ps;
    ps.p = pattern;
    ps.prog = pr;
    ps.next_group = 1;
    ps.error = 0;

    uint32_t s0 = emit_inst(&ps, OP_SAVE);
    pr->insts[s0].slot = 0;
    parse_alt(&ps);
    uint32_t s1 = emit_inst(&ps, OP_SAVE);
    pr->insts[s1].slot = 1;
    emit_inst(&ps, OP_MATCH);

    pr->num_groups = ps.next_group < MAX_CAPS ? ps.next_group : MAX_CAPS;
    if (ps.error) {
        regex_free(pr);
        return NULL;
    }
    return pr;
}

void regex_free(RegexProg *prog) {
    if (!prog) return;
    glorp_free(prog->insts);
    glorp_free(prog);
}
