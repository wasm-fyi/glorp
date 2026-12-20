module earley;

const usz MAX_SYMS = 64;
const usz MAX_RULES = 96;
const usz MAX_RHS = 8;
const uint NT_BASE = 32; // Terminals: 0..31, Nonterminals: 32..63

struct Rule {
    uint lhs;
    uint rhs_len;
    uint[MAX_RHS] rhs;
}

struct Grammar {
    uint start_sym;
    uint num_rules;
    Rule[MAX_RULES] rules;
    ulong nullable_mask;      // bit (sym - NT_BASE) set if sym =>* epsilon
    uint[32] rules_by_nt_off; // CSR start offset into sorted_rule_ids
    uint[32] rules_by_nt_cnt; // count of productions for nt
    uint[MAX_RULES] sorted_rule_ids;
}

fn bool is_nonterm(uint sym) @inline {
    return sym >= NT_BASE;
}

fn bool is_nullable(Grammar* g, uint sym) @inline {
    if (sym < NT_BASE) return false;
    return (g.nullable_mask & (1UL << (sym - NT_BASE))) != 0;
}

fn void grammar_init(Grammar* g, uint start_sym) {
    g.start_sym = start_sym;
    g.num_rules = 0;
    g.nullable_mask = 0;
    for (int i = 0; i < 32; i++) {
        g.rules_by_nt_off[i] = 0;
        g.rules_by_nt_cnt[i] = 0;
    }
}

fn void grammar_add_rule(Grammar* g, uint lhs, uint[] rhs) {
    if (g.num_rules >= MAX_RULES) return;
    Rule* r = &g.rules[g.num_rules];
    r.lhs = lhs;
    uint len = (uint)rhs.len;
    if (len > MAX_RHS) len = MAX_RHS;
    r.rhs_len = len;
    for (uint i = 0; i < len; i++) {
        r.rhs[i] = rhs[i];
    }
    g.num_rules++;
}

fn void grammar_finalize(Grammar* g) {
    // 1. Fixed-point nullable closure
    ulong null_m = 0;
    bool changed = true;
    while (changed) {
        changed = false;
        for (uint r = 0; r < g.num_rules; r++) {
            Rule* rule = &g.rules[r];
            uint nt_bit = rule.lhs - NT_BASE;
            if ((null_m & (1UL << nt_bit)) != 0) continue;
            bool all_null = true;
            for (uint j = 0; j < rule.rhs_len; j++) {
                uint s = rule.rhs[j];
                if (s < NT_BASE || (null_m & (1UL << (s - NT_BASE))) == 0) {
                    all_null = false;
                    break;
                }
            }
            if (all_null) {
                null_m |= (1UL << nt_bit);
                changed = true;
            }
        }
    }
    g.nullable_mask = null_m;

    // 2. Build CSR index of productions by LHS nonterminal
    for (int i = 0; i < 32; i++) {
        g.rules_by_nt_cnt[i] = 0;
    }
    for (uint r = 0; r < g.num_rules; r++) {
        uint idx = g.rules[r].lhs - NT_BASE;
        if (idx < 32) g.rules_by_nt_cnt[idx]++;
    }
    uint acc = 0;
    uint[32] cursor;
    for (int i = 0; i < 32; i++) {
        g.rules_by_nt_off[i] = acc;
        cursor[i] = acc;
        acc += g.rules_by_nt_cnt[i];
    }
    for (uint r = 0; r < g.num_rules; r++) {
        uint idx = g.rules[r].lhs - NT_BASE;
        if (idx < 32) {
            g.sorted_rule_ids[cursor[idx]++] = r;
        }
    }
}
