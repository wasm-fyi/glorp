#include "regex_ast.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

namespace re {

static uint32_t hash_node(const FlatNode &n) {
    uint32_t h = n.kind * 2654435761u;
    h ^= n.lhs * 2246822519u;
    h = (h << 13) | (h >> 19);
    h ^= n.rhs * 3266489917u;
    h ^= n.w2 * 668265263u;
    h ^= n.w3 * 374761393u;
    return h ^ (h >> 16);
}

static bool nodes_equal(const FlatNode &a, const FlatNode &b) {
    return a.kind == b.kind && a.lhs == b.lhs && a.rhs == b.rhs &&
           a.w2 == b.w2 && a.w3 == b.w3;
}

void RegexArena::init(uint32_t max_nodes) {
    nodes = (FlatNode *)glorp_malloc((size_t)max_nodes * sizeof(FlatNode));
    cap = max_nodes;
    count = 0;

    uint32_t ht_sz = 1;
    while (ht_sz < max_nodes * 2) ht_sz <<= 1;
    ht = (uint32_t *)glorp_malloc((size_t)ht_sz * sizeof(uint32_t));
    for (uint32_t i = 0; i < ht_sz; i++) ht[i] = 0xffffffffu;
    ht_mask = ht_sz - 1;

    id_empty = intern(FlatNode{RE_EMPTY, 0, 0, 0, 0, 0});
    id_eps   = intern(FlatNode{RE_EPS,   0, 0, 1, 0, 0});

    CharSet all{};
    all.w[0] = all.w[1] = all.w[2] = all.w[3] = 0xffffffffu;
    id_any = mk_cls(all);
    id_sigma_star = mk_star(id_any);
}

uint32_t RegexArena::intern(const FlatNode &n) {
    uint32_t h = hash_node(n) & ht_mask;
    while (ht[h] != 0xffffffffu) {
        uint32_t idx = ht[h];
        if (nodes_equal(nodes[idx], n)) return idx;
        h = (h + 1) & ht_mask;
    }
    if (count >= cap) return 0;
    uint32_t id = count++;
    nodes[id] = n;
    ht[h] = id;
    return id;
}

uint32_t RegexArena::mk_cls(const CharSet &cs) {
    if (cs.empty()) return id_empty;
    FlatNode n{RE_CLS, cs.w[0], cs.w[1], 0, cs.w[2], cs.w[3]};
    return intern(n);
}

static void flatten_assoc(const RegexArena &a, NodeKind kind, uint32_t r, uint32_t *out, uint32_t &len, uint32_t max_len) {
    if (a.nodes[r].kind == kind) {
        flatten_assoc(a, kind, a.nodes[r].lhs, out, len, max_len);
        flatten_assoc(a, kind, a.nodes[r].rhs, out, len, max_len);
    } else if (len < max_len) {
        out[len++] = r;
    }
}

static void sort_u32(uint32_t *arr, uint32_t n) {
    for (uint32_t i = 1; i < n; i++) {
        uint32_t k = arr[i];
        int32_t j = (int32_t)i - 1;
        while (j >= 0 && arr[j] > k) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = k;
    }
}

uint32_t RegexArena::mk_alt(uint32_t a, uint32_t b) {
    if (a == id_empty) return b;
    if (b == id_empty) return a;
    if (a == id_sigma_star || b == id_sigma_star) return id_sigma_star;
    if (a == b) return a;

    // ACI normalization: flatten, sort, deduplicate, merge adjacent CharSet literals
    uint32_t items[64];
    uint32_t n = 0;
    flatten_assoc(*this, RE_ALT, a, items, n, 64);
    flatten_assoc(*this, RE_ALT, b, items, n, 64);
    sort_u32(items, n);

    uint32_t uniq[64];
    uint32_t un = 0;
    CharSet merged_cls{};
    bool has_cls = false;
    for (uint32_t i = 0; i < n; i++) {
        uint32_t cur = items[i];
        if (cur == id_empty) continue;
        if (cur == id_sigma_star) return id_sigma_star;
        if (nodes[cur].kind == RE_CLS) {
            merged_cls.w[0] |= nodes[cur].lhs;
            merged_cls.w[1] |= nodes[cur].rhs;
            merged_cls.w[2] |= nodes[cur].w2;
            merged_cls.w[3] |= nodes[cur].w3;
            has_cls = true;
            continue;
        }
        if (un == 0 || uniq[un - 1] != cur) {
            uniq[un++] = cur;
        }
    }
    if (has_cls) {
        uint32_t cid = mk_cls(merged_cls);
        if (cid != id_empty) uniq[un++] = cid;
        sort_u32(uniq, un);
    }
    if (un == 0) return id_empty;
    uint32_t acc = uniq[0];
    for (uint32_t i = 1; i < un; i++) {
        if (uniq[i] == acc) continue;
        uint32_t nl = (is_nullable(acc) || is_nullable(uniq[i])) ? 1u : 0u;
        acc = intern(FlatNode{RE_ALT, acc, uniq[i], nl, 0, 0});
    }
    return acc;
}

uint32_t RegexArena::mk_and(uint32_t a, uint32_t b) {
    if (a == id_empty || b == id_empty) return id_empty;
    if (a == id_sigma_star) return b;
    if (b == id_sigma_star) return a;
    if (a == b) return a;

    uint32_t items[64];
    uint32_t n = 0;
    flatten_assoc(*this, RE_AND, a, items, n, 64);
    flatten_assoc(*this, RE_AND, b, items, n, 64);
    sort_u32(items, n);

    uint32_t uniq[64];
    uint32_t un = 0;
    for (uint32_t i = 0; i < n; i++) {
        uint32_t cur = items[i];
        if (cur == id_empty) return id_empty;
        if (cur == id_sigma_star) continue;
        if (un == 0 || uniq[un - 1] != cur) {
            uniq[un++] = cur;
        }
    }
    if (un == 0) return id_sigma_star;
    uint32_t acc = uniq[0];
    for (uint32_t i = 1; i < un; i++) {
        uint32_t nl = (is_nullable(acc) && is_nullable(uniq[i])) ? 1u : 0u;
        acc = intern(FlatNode{RE_AND, acc, uniq[i], nl, 0, 0});
    }
    return acc;
}

uint32_t RegexArena::mk_seq(uint32_t a, uint32_t b) {
    if (a == id_empty || b == id_empty) return id_empty;
    if (a == id_eps) return b;
    if (b == id_eps) return a;
    if (nodes[a].kind == RE_SEQ) {
        // Right-associate sequences for canonical sharing
        uint32_t tail = mk_seq(nodes[a].rhs, b);
        uint32_t nl = (is_nullable(nodes[a].lhs) && is_nullable(tail)) ? 1u : 0u;
        return intern(FlatNode{RE_SEQ, nodes[a].lhs, tail, nl, 0, 0});
    }
    uint32_t nl = (is_nullable(a) && is_nullable(b)) ? 1u : 0u;
    return intern(FlatNode{RE_SEQ, a, b, nl, 0, 0});
}

uint32_t RegexArena::mk_star(uint32_t a) {
    if (a == id_empty || a == id_eps) return id_eps;
    if (nodes[a].kind == RE_STAR) return a;
    return intern(FlatNode{RE_STAR, a, 0, 1, 0, 0});
}

uint32_t RegexArena::mk_not(uint32_t a) {
    if (nodes[a].kind == RE_NOT) return nodes[a].lhs;
    uint32_t nl = is_nullable(a) ? 0u : 1u;
    return intern(FlatNode{RE_NOT, a, 0, nl, 0, 0});
}

uint32_t RegexArena::deriv(uint32_t r, uint8_t c) {
    const FlatNode n = nodes[r];
    switch (n.kind) {
        case RE_EMPTY:
        case RE_EPS:
            return id_empty;
        case RE_CLS: {
            CharSet cs{n.lhs, n.rhs, n.w2, n.w3};
            return cs.contains(c) ? id_eps : id_empty;
        }
        case RE_ALT:
            return mk_alt(deriv(n.lhs, c), deriv(n.rhs, c));
        case RE_AND:
            return mk_and(deriv(n.lhs, c), deriv(n.rhs, c));
        case RE_SEQ: {
            uint32_t d1 = mk_seq(deriv(n.lhs, c), n.rhs);
            if (is_nullable(n.lhs)) {
                return mk_alt(d1, deriv(n.rhs, c));
            }
            return d1;
        }
        case RE_STAR:
            return mk_seq(deriv(n.lhs, c), r);
        case RE_NOT:
            return mk_not(deriv(n.lhs, c));
        default:
            return id_empty;
    }
}

/* Extended regex parser:
 *   expr   := and_e ('|' and_e)*
 *   and_e  := seq_e ('&' seq_e)*
 *   seq_e  := unary_e*
 *   unary  := '~' unary | atom ('*' | '+' | '?')*
 *   atom   := '(' expr ')' | '[' ... ']' | '.' | escaped | char
 */
struct ReParser {
    RegexArena &a;
    const char *p;

    void skip_ws() {
        while (*p == ' ' || *p == '\t' || *p == '\n') p++;
    }

    uint32_t parse_expr() {
        uint32_t lhs = parse_and();
        while (*p == '|') {
            p++;
            lhs = a.mk_alt(lhs, parse_and());
        }
        return lhs;
    }

    uint32_t parse_and() {
        uint32_t lhs = parse_seq();
        while (*p == '&') {
            p++;
            lhs = a.mk_and(lhs, parse_seq());
        }
        return lhs;
    }

    uint32_t parse_seq() {
        uint32_t acc = a.id_eps;
        bool any = false;
        while (*p && *p != '|' && *p != '&' && *p != ')') {
            uint32_t u = parse_unary();
            acc = any ? a.mk_seq(acc, u) : u;
            any = true;
        }
        return acc;
    }

    uint32_t parse_unary() {
        if (*p == '~') {
            p++;
            return a.mk_not(parse_unary());
        }
        uint32_t base = parse_atom();
        while (*p == '*' || *p == '+' || *p == '?') {
            char q = *p++;
            if (q == '*') base = a.mk_star(base);
            else if (q == '+') base = a.mk_seq(base, a.mk_star(base));
            else if (q == '?') base = a.mk_alt(a.id_eps, base);
        }
        return base;
    }

    uint32_t parse_atom() {
        if (*p == '(') {
            p++;
            uint32_t e = parse_expr();
            if (*p == ')') p++;
            return e;
        }
        if (*p == '.') {
            p++;
            return a.id_any;
        }
        if (*p == '[') {
            p++;
            bool neg = false;
            if (*p == '^') { neg = true; p++; }
            CharSet cs{};
            while (*p && *p != ']') {
                uint8_t lo = (uint8_t)*p++;
                if (lo == '\\' && *p) lo = (uint8_t)*p++;
                if (*p == '-' && p[1] && p[1] != ']') {
                    p++;
                    uint8_t hi = (uint8_t)*p++;
                    if (hi == '\\' && *p) hi = (uint8_t)*p++;
                    cs.set_range(lo, hi);
                } else {
                    cs.set(lo);
                }
            }
            if (*p == ']') p++;
            if (neg) cs.invert_ascii();
            return a.mk_cls(cs);
        }
        if (*p == '\\' && p[1]) {
            p++;
        }
        CharSet cs{};
        if (*p) {
            cs.set((uint8_t)*p++);
        }
        return a.mk_cls(cs);
    }
};

uint32_t parse_extended_regex(RegexArena &arena, const char *src) {
    ReParser rp{arena, src};
    return rp.parse_expr();
}

static void collect_char_classes(const RegexArena &arena, uint32_t r, CharSet *classes, uint32_t &cnt, uint8_t *visited) {
    if (r >= 4096 || visited[r]) return;
    visited[r] = 1;
    const FlatNode &n = arena.nodes[r];
    if (n.kind == RE_CLS) {
        if (cnt < 32) {
            classes[cnt++] = CharSet{n.lhs, n.rhs, n.w2, n.w3};
        }
    } else if (n.kind == RE_STAR || n.kind == RE_NOT) {
        collect_char_classes(arena, n.lhs, classes, cnt, visited);
    } else if (n.kind == RE_ALT || n.kind == RE_SEQ || n.kind == RE_AND) {
        collect_char_classes(arena, n.lhs, classes, cnt, visited);
        collect_char_classes(arena, n.rhs, classes, cnt, visited);
    }
}

static void compute_minterms(const RegexArena &arena, uint32_t root, DFA &dfa) {
    CharSet raw[32];
    uint32_t raw_cnt = 0;
    uint8_t visited[4096];
    memset(visited, 0, sizeof(visited));
    collect_char_classes(arena, root, raw, raw_cnt, visited);

    // Signature of each ASCII char across collected CharSets partitions [0..127] into minterms
    uint32_t sigs[128];
    for (uint32_t c = 0; c < 128; c++) {
        uint32_t s = 0;
        for (uint32_t k = 0; k < raw_cnt && k < 31; k++) {
            if (raw[k].contains((uint8_t)c)) s |= (1u << k);
        }
        sigs[c] = s;
    }

    uint32_t uniq_sigs[DFA::MAX_CLASSES];
    dfa.num_classes = 0;
    for (uint32_t c = 0; c < 128; c++) {
        uint32_t found = 0xffffffffu;
        for (uint32_t j = 0; j < dfa.num_classes; j++) {
            if (uniq_sigs[j] == sigs[c]) {
                found = j;
                break;
            }
        }
        if (found == 0xffffffffu) {
            if (dfa.num_classes < DFA::MAX_CLASSES) {
                found = dfa.num_classes++;
                uniq_sigs[found] = sigs[c];
                dfa.class_rep[found] = (uint8_t)c;
            } else {
                found = DFA::MAX_CLASSES - 1;
            }
        }
        dfa.char_to_class[c] = (uint8_t)found;
    }
}

static void minimize_dfa(DFA &dfa) {
    // Moore partition refinement on reachable DFA states
    uint32_t part[DFA::MAX_STATES];
    uint32_t next_part[DFA::MAX_STATES];
    uint32_t n = dfa.num_states;
    if (n == 0) return;

    for (uint32_t i = 0; i < n; i++) {
        part[i] = dfa.accepting[i] ? 1u : 0u;
    }

    for (uint32_t iter = 0; iter < n; iter++) {
        bool changed = false;
        uint32_t num_groups = 0;
        for (uint32_t i = 0; i < n; i++) {
            bool placed = false;
            for (uint32_t j = 0; j < i; j++) {
                if (part[i] != part[j]) continue;
                bool same = true;
                for (uint32_t c = 0; c < dfa.num_classes; c++) {
                    if (part[dfa.trans[i][c]] != part[dfa.trans[j][c]]) {
                        same = false;
                        break;
                    }
                }
                if (same) {
                    next_part[i] = next_part[j];
                    placed = true;
                    break;
                }
            }
            if (!placed) {
                next_part[i] = num_groups++;
            }
        }
        for (uint32_t i = 0; i < n; i++) {
            if (next_part[i] != part[i]) changed = true;
            part[i] = next_part[i];
        }
        if (!changed) break;
    }

    uint32_t min_n = 0;
    uint32_t rep[DFA::MAX_STATES];
    for (uint32_t i = 0; i < n; i++) {
        if (part[i] >= min_n) {
            min_n = part[i] + 1;
        }
        rep[part[i]] = i;
    }

    DFA min_dfa;
    memset(&min_dfa, 0, sizeof(min_dfa));
    memcpy(min_dfa.char_to_class, dfa.char_to_class, 128);
    memcpy(min_dfa.class_rep, dfa.class_rep, DFA::MAX_CLASSES);
    min_dfa.num_classes = dfa.num_classes;
    min_dfa.num_states = min_n;
    min_dfa.start_state = part[dfa.start_state];

    for (uint32_t g = 0; g < min_n; g++) {
        uint32_t r = rep[g];
        min_dfa.accepting[g] = dfa.accepting[r];
        for (uint32_t c = 0; c < dfa.num_classes; c++) {
            min_dfa.trans[g][c] = (uint16_t)part[dfa.trans[r][c]];
        }
    }
    dfa = min_dfa;
}

void compile_minimal_dfa(RegexArena &arena, uint32_t root, DFA &out_dfa) {
    memset(&out_dfa, 0, sizeof(out_dfa));
    compute_minterms(arena, root, out_dfa);

    uint32_t state_regex[DFA::MAX_STATES];
    uint32_t n = 0;
    auto find_or_add = [&](uint32_t rx) -> uint16_t {
        for (uint32_t i = 0; i < n; i++) {
            if (state_regex[i] == rx) return (uint16_t)i;
        }
        if (n >= DFA::MAX_STATES) return 0;
        uint16_t id = (uint16_t)n++;
        state_regex[id] = rx;
        out_dfa.accepting[id] = arena.is_nullable(rx) ? 1u : 0u;
        return id;
    };

    out_dfa.start_state = find_or_add(root);
    for (uint32_t q = 0; q < n; q++) {
        uint32_t rx = state_regex[q];
        for (uint32_t c = 0; c < out_dfa.num_classes; c++) {
            uint32_t dr = arena.deriv(rx, out_dfa.class_rep[c]);
            out_dfa.trans[q][c] = find_or_add(dr);
        }
    }
    out_dfa.num_states = n;
    minimize_dfa(out_dfa);
}

bool DFA::match(const char *s, uint32_t len) const {
    uint32_t st = start_state;
    for (uint32_t i = 0; i < len; i++) {
        uint8_t ch = (uint8_t)s[i];
        uint8_t cls = (ch < 128) ? char_to_class[ch] : 0;
        st = trans[st][cls];
    }
    return accepting[st] != 0;
}

uint64_t hash_dfa_canonical(const DFA &dfa) {
    uint64_t h = XXH64(&dfa.num_states, sizeof(dfa.num_states), 0x42525A33ULL);
    h = XXH64(&dfa.num_classes, sizeof(dfa.num_classes), h);
    h = XXH64(dfa.accepting, dfa.num_states, h);
    for (uint32_t s = 0; s < dfa.num_states; s++) {
        h = XXH64(dfa.trans[s], dfa.num_classes * sizeof(uint16_t), h);
    }
    return h;
}

} // namespace re
