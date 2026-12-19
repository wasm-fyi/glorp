#include "waf.hpp"
#include <string.h>

struct Frag {
    int32_t start;
    int32_t *out_slots;
    uint32_t out_count;
};

struct Compiler {
    NfaProgram *prog;
    const char *pat;
    uint32_t pos;
    uint32_t len;
    bool ci;
    uint32_t rule_bit;

    int32_t *slot_pool;
    uint32_t pool_used;

    int32_t alloc_state(uint32_t op, uint32_t lo, uint32_t hi, int32_t o1, int32_t o2, uint32_t rmask) {
        if (prog->state_count >= MAX_NFA_STATES) return -1;
        int32_t id = (int32_t)prog->state_count++;
        prog->ops[id] = op;
        prog->lo[id] = lo;
        prog->hi[id] = hi;
        prog->out1[id] = o1;
        prog->out2[id] = o2;
        prog->rule_mask[id] = rmask;
        waf_nfa_write_state((uint32_t)id, op, lo, hi, o1, o2, rmask);
        return id;
    }

    int32_t *alloc_slots(uint32_t n) {
        int32_t *p = slot_pool + pool_used;
        pool_used += n;
        return p;
    }

    void patch(const Frag &f, int32_t target) {
        for (uint32_t i = 0; i < f.out_count; i++) {
            int32_t encoded = f.out_slots[i];
            int32_t st = encoded >> 1;
            if ((encoded & 1) == 0) {
                prog->out1[st] = target;
            } else {
                prog->out2[st] = target;
            }
            waf_nfa_write_state((uint32_t)st, prog->ops[st], prog->lo[st], prog->hi[st],
                                prog->out1[st], prog->out2[st], prog->rule_mask[st]);
        }
    }

    Frag append_frag(const Frag &a, const Frag &b) {
        patch(a, b.start);
        return {a.start, b.out_slots, b.out_count};
    }

    Frag clone_frag_atom(uint32_t saved_pos);

    Frag parse_alt();
    Frag parse_concat();
    Frag parse_quant();
    Frag parse_atom();
};

static inline uint8_t to_lo(uint8_t c) { return (c >= 'A' && c <= 'Z') ? (uint8_t)(c + 32) : c; }
static inline uint8_t to_hi(uint8_t c) { return (c >= 'a' && c <= 'z') ? (uint8_t)(c - 32) : c; }

static void add_char_ci(CharClass256 &cc, uint8_t c, bool ci) {
    if (ci && ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) {
        cc.set(to_lo(c));
        cc.set(to_hi(c));
    } else {
        cc.set(c);
    }
}

Frag Compiler::parse_atom() {
    if (pos >= len) return {-1, nullptr, 0};
    char ch = pat[pos];

    if (ch == '(') {
        pos++;
        if (pos + 1 < len && pat[pos] == '?' && pat[pos + 1] == ':') pos += 2;
        Frag inner = parse_alt();
        if (pos < len && pat[pos] == ')') pos++;
        return inner;
    }

    if (ch == '[') {
        pos++;
        CharClass256 cc{};
        bool neg = false;
        if (pos < len && pat[pos] == '^') {
            neg = true;
            pos++;
        }
        bool first = true;
        while (pos < len && (first || pat[pos] != ']')) {
            first = false;
            uint8_t c0 = (uint8_t)pat[pos++];
            if (c0 == '\\' && pos < len) {
                char esc = pat[pos++];
                if (esc == 'd') { for (uint8_t d = '0'; d <= '9'; d++) cc.set(d); continue; }
                if (esc == 's') { cc.set(' '); cc.set('\t'); cc.set('\r'); cc.set('\n'); continue; }
                if (esc == 'w') {
                    for (uint8_t d = '0'; d <= '9'; d++) cc.set(d);
                    for (uint8_t d = 'a'; d <= 'z'; d++) cc.set(d);
                    for (uint8_t d = 'A'; d <= 'Z'; d++) cc.set(d);
                    cc.set('_');
                    continue;
                }
                c0 = (uint8_t)esc;
            }
            if (pos + 1 < len && pat[pos] == '-' && pat[pos + 1] != ']') {
                pos++;
                uint8_t c1 = (uint8_t)pat[pos++];
                if (c0 <= c1) {
                    for (uint32_t c = c0; c <= c1; c++) add_char_ci(cc, (uint8_t)c, ci);
                }
            } else {
                add_char_ci(cc, c0, ci);
            }
        }
        if (pos < len && pat[pos] == ']') pos++;
        if (neg) cc.invert();
        uint32_t cid = prog->class_count++;
        prog->classes[cid] = cc;
        int32_t st = alloc_state(OP_CLASS, cid, 0, -1, -1, 0);
        int32_t *sl = alloc_slots(1);
        sl[0] = (st << 1) | 0;
        return {st, sl, 1};
    }

    if (ch == '.') {
        pos++;
        int32_t st = alloc_state(OP_ANY, 0, 0, -1, -1, 0);
        int32_t *sl = alloc_slots(1);
        sl[0] = (st << 1) | 0;
        return {st, sl, 1};
    }

    if (ch == '\\' && pos + 1 < len) {
        pos++;
        char esc = pat[pos++];
        if (esc == 'd' || esc == 'w' || esc == 's') {
            CharClass256 cc{};
            if (esc == 'd') {
                for (uint8_t d = '0'; d <= '9'; d++) cc.set(d);
            } else if (esc == 's') {
                cc.set(' '); cc.set('\t'); cc.set('\r'); cc.set('\n');
            } else {
                for (uint8_t d = '0'; d <= '9'; d++) cc.set(d);
                for (uint8_t d = 'a'; d <= 'z'; d++) cc.set(d);
                for (uint8_t d = 'A'; d <= 'Z'; d++) cc.set(d);
                cc.set('_');
            }
            uint32_t cid = prog->class_count++;
            prog->classes[cid] = cc;
            int32_t st = alloc_state(OP_CLASS, cid, 0, -1, -1, 0);
            int32_t *sl = alloc_slots(1);
            sl[0] = (st << 1) | 0;
            return {st, sl, 1};
        }
        uint8_t lit = (uint8_t)esc;
        if (ci && ((lit >= 'a' && lit <= 'z') || (lit >= 'A' && lit <= 'Z'))) {
            int32_t st = alloc_state(OP_RANGE, to_lo(lit), to_hi(lit), -1, -1, 0);
            int32_t *sl = alloc_slots(1);
            sl[0] = (st << 1) | 0;
            return {st, sl, 1};
        }
        int32_t st = alloc_state(OP_CHAR, lit, lit, -1, -1, 0);
        int32_t *sl = alloc_slots(1);
        sl[0] = (st << 1) | 0;
        return {st, sl, 1};
    }

    pos++;
    uint8_t lit = (uint8_t)ch;
    if (ci && ((lit >= 'a' && lit <= 'z') || (lit >= 'A' && lit <= 'Z'))) {
        int32_t st = alloc_state(OP_RANGE, to_lo(lit), to_hi(lit), -1, -1, 0);
        int32_t *sl = alloc_slots(1);
        sl[0] = (st << 1) | 0;
        return {st, sl, 1};
    }
    int32_t st = alloc_state(OP_CHAR, lit, lit, -1, -1, 0);
    int32_t *sl = alloc_slots(1);
    sl[0] = (st << 1) | 0;
    return {st, sl, 1};
}

Frag Compiler::parse_quant() {
    uint32_t atom_start = pos;
    Frag f = parse_atom();
    if (f.start < 0) return f;

    while (pos < len) {
        char q = pat[pos];
        if (q == '*') {
            pos++;
            int32_t sp = alloc_state(OP_SPLIT, 0, 0, f.start, -1, 0);
            patch(f, sp);
            int32_t *sl = alloc_slots(1);
            sl[0] = (sp << 1) | 1;
            f = {sp, sl, 1};
        } else if (q == '+') {
            pos++;
            int32_t sp = alloc_state(OP_SPLIT, 0, 0, f.start, -1, 0);
            patch(f, sp);
            int32_t *sl = alloc_slots(1);
            sl[0] = (sp << 1) | 1;
            f = {f.start, sl, 1};
        } else if (q == '?') {
            pos++;
            int32_t sp = alloc_state(OP_SPLIT, 0, 0, f.start, -1, 0);
            int32_t *sl = alloc_slots(f.out_count + 1);
            for (uint32_t i = 0; i < f.out_count; i++) sl[i] = f.out_slots[i];
            sl[f.out_count] = (sp << 1) | 1;
            f = {sp, sl, f.out_count + 1};
        } else if (q == '{') {
            // Bounded repetition {n} or {n,m}
            uint32_t save = pos + 1;
            uint32_t nmin = 0, nmax = 0;
            while (save < len && pat[save] >= '0' && pat[save] <= '9') {
                nmin = nmin * 10u + (uint32_t)(pat[save++] - '0');
            }
            bool has_comma = false;
            if (save < len && pat[save] == ',') {
                has_comma = true;
                save++;
                while (save < len && pat[save] >= '0' && pat[save] <= '9') {
                    nmax = nmax * 10u + (uint32_t)(pat[save++] - '0');
                }
            }
            if (save < len && pat[save] == '}' && nmin > 0 && nmin <= 8) {
                uint32_t atom_end = pos;
                pos = save + 1;
                Frag acc = f;
                for (uint32_t r = 1; r < nmin; r++) {
                    uint32_t cur_pos = pos;
                    pos = atom_start;
                    uint32_t saved_len = len;
                    len = atom_end;
                    Frag dup = parse_atom();
                    len = saved_len;
                    pos = cur_pos;
                    acc = append_frag(acc, dup);
                }
                if (has_comma && nmax > nmin && nmax <= 8) {
                    for (uint32_t r = nmin; r < nmax; r++) {
                        uint32_t cur_pos = pos;
                        pos = atom_start;
                        uint32_t saved_len = len;
                        len = atom_end;
                        Frag dup = parse_atom();
                        len = saved_len;
                        pos = cur_pos;
                        int32_t sp = alloc_state(OP_SPLIT, 0, 0, dup.start, -1, 0);
                        int32_t *sl = alloc_slots(dup.out_count + 1);
                        for (uint32_t i = 0; i < dup.out_count; i++) sl[i] = dup.out_slots[i];
                        sl[dup.out_count] = (sp << 1) | 1;
                        Frag opt = {sp, sl, dup.out_count + 1};
                        acc = append_frag(acc, opt);
                    }
                }
                f = acc;
            } else {
                break;
            }
        } else {
            break;
        }
    }
    return f;
}

Frag Compiler::parse_concat() {
    Frag acc{-1, nullptr, 0};
    while (pos < len && pat[pos] != '|' && pat[pos] != ')') {
        Frag f = parse_quant();
        if (f.start < 0) break;
        if (acc.start < 0) acc = f;
        else acc = append_frag(acc, f);
    }
    return acc;
}

Frag Compiler::parse_alt() {
    Frag left = parse_concat();
    while (pos < len && pat[pos] == '|') {
        pos++;
        Frag right = parse_concat();
        if (left.start < 0) {
            left = right;
        } else if (right.start >= 0) {
            int32_t sp = alloc_state(OP_SPLIT, 0, 0, left.start, right.start, 0);
            int32_t *sl = alloc_slots(left.out_count + right.out_count);
            for (uint32_t i = 0; i < left.out_count; i++) sl[i] = left.out_slots[i];
            for (uint32_t i = 0; i < right.out_count; i++) sl[left.out_count + i] = right.out_slots[i];
            left = {sp, sl, left.out_count + right.out_count};
        }
    }
    return left;
}

void nfa_program_init(NfaProgram &prog) {
    memset(&prog, 0, sizeof(prog));
    prog.root_state = -1;
}

bool compile_waf_rules(NfaProgram &prog, const WafRule *rules, uint32_t num_rules) {
    nfa_program_init(prog);
    int32_t *pool = (int32_t *)glorp_malloc(4096u * sizeof(int32_t));
    int32_t combined_root = -1;

    for (uint32_t r = 0; r < num_rules; r++) {
        Compiler c{};
        c.prog = &prog;
        c.pat = rules[r].pattern;
        c.pos = 0;
        c.len = (uint32_t)strlen(rules[r].pattern);
        c.ci = rules[r].case_insensitive;
        c.rule_bit = 1u << rules[r].id;
        c.slot_pool = pool;
        c.pool_used = 0;

        // Prepend implicit `.*` unanchored search prefix per rule? Even better:
        // keep a single global `OP_ANY*` self-loop at `combined_root` so scanning never resets!
        Frag f = c.parse_alt();
        if (f.start < 0) return false;
        int32_t match_st = c.alloc_state(OP_MATCH, 0, 0, -1, -1, c.rule_bit);
        if (match_st < 0) return false;
        c.patch(f, match_st);

        if (combined_root < 0) {
            combined_root = f.start;
        } else {
            combined_root = c.alloc_state(OP_SPLIT, 0, 0, combined_root, f.start, 0);
            if (combined_root < 0) return false;
        }
    }

    // Wrap with unanchored `.*?` prefix loop so a single linear DFA pass finds all matches at any offset
    if (prog.state_count + 2u >= MAX_NFA_STATES) return false;
    int32_t any_id = (int32_t)prog.state_count++;
    int32_t entry_split = (int32_t)prog.state_count++;
    prog.ops[any_id] = OP_ANY;
    prog.out1[any_id] = entry_split;
    prog.out2[any_id] = -1;
    waf_nfa_write_state((uint32_t)any_id, OP_ANY, 0, 0, entry_split, -1, 0);

    prog.ops[entry_split] = OP_SPLIT;
    prog.out1[entry_split] = combined_root;
    prog.out2[entry_split] = any_id;
    waf_nfa_write_state((uint32_t)entry_split, OP_SPLIT, 0, 0, combined_root, any_id, 0);

    prog.root_state = entry_split;
    return true;
}
