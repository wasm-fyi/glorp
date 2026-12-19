#include "waf.hpp"
#include "xxhash.h"
#include <string.h>

struct StateSet {
    uint64_t bits[8];
};

static inline void set_bit(StateSet &s, int32_t id) {
    uint32_t u = (uint32_t)id;
    s.bits[u >> 6] |= (1ULL << (u & 63u));
}

static inline bool has_bit(const StateSet &s, int32_t id) {
    uint32_t u = (uint32_t)id;
    return ((s.bits[u >> 6] >> (u & 63u)) & 1ULL) != 0;
}

static uint32_t compute_epsilon_closure(const NfaProgram &prog, StateSet &set, const int32_t *seeds, uint32_t seed_cnt) {
    int32_t stack[MAX_NFA_STATES];
    uint32_t top = 0;
    uint32_t accept_mask = 0;

    for (uint32_t i = 0; i < seed_cnt; i++) {
        int32_t s = seeds[i];
        if (s >= 0 && !has_bit(set, s)) {
            set_bit(set, s);
            stack[top++] = s;
        }
    }

    while (top > 0) {
        int32_t s = stack[--top];
        uint32_t op = prog.ops[s];
        if (op == OP_SPLIT) {
            int32_t o1 = prog.out1[s];
            int32_t o2 = prog.out2[s];
            if (o1 >= 0 && !has_bit(set, o1)) {
                set_bit(set, o1);
                stack[top++] = o1;
            }
            if (o2 >= 0 && !has_bit(set, o2)) {
                set_bit(set, o2);
                stack[top++] = o2;
            }
        } else if (op == OP_MATCH) {
            accept_mask |= prog.rule_mask[s];
        }
    }
    return accept_mask;
}

static uint32_t intern_dfa_state(DfaCache &cache, const StateSet &set, uint32_t accept_mask) {
    uint64_t h = XXH64(set.bits, sizeof(set.bits), 0x9e3779b97f4a7c15ULL);
    for (uint32_t i = 0; i < cache.state_count; i++) {
        if (cache.state_hashes[i] == h && waf_dfa_bitset_eq(i, set.bits) == 1ULL) {
            return i;
        }
    }
    if (cache.state_count >= MAX_DFA_STATES) {
        return cache.start_dfa;
    }
    uint32_t id = cache.state_count++;
    cache.state_hashes[id] = h;
    for (int w = 0; w < 8; w++) cache.state_bitsets[id][w] = set.bits[w];
    waf_dfa_init_state(id, set.bits, accept_mask);
    return id;
}

void dfa_cache_init(DfaCache &cache, const NfaProgram &prog) {
    memset(&cache, 0, sizeof(cache));
    StateSet start{};
    int32_t seeds[1] = {prog.root_state};
    uint32_t acc = compute_epsilon_closure(prog, start, seeds, 1u);
    cache.start_dfa = intern_dfa_state(cache, start, acc);
}

static uint32_t slow_nfa_step_and_cache(const NfaProgram &prog, DfaCache &cache, uint32_t cur_dfa, uint8_t ch) {
    int32_t next_seeds[MAX_NFA_STATES];
    uint32_t seed_cnt = 0;

    for (uint32_t w = 0; w < 8u; w++) {
        uint64_t word = cache.state_bitsets[cur_dfa][w];
        while (word != 0ULL) {
            uint32_t bit = (uint32_t)__builtin_ctzll(word);
            word &= (word - 1ULL);
            uint32_t st = (w << 6) | bit;
            if (st >= prog.state_count) continue;

            uint32_t op = prog.ops[st];
            bool match = false;
            switch (op) {
                case OP_CHAR:
                    match = (ch == (uint8_t)prog.lo[st]);
                    break;
                case OP_RANGE:
                    match = (ch == (uint8_t)prog.lo[st] || ch == (uint8_t)prog.hi[st]);
                    break;
                case OP_ANY:
                    match = (ch != '\n');
                    break;
                case OP_CLASS:
                    match = prog.classes[prog.lo[st]].test(ch);
                    break;
                default:
                    break;
            }
            if (match && prog.out1[st] >= 0) {
                next_seeds[seed_cnt++] = prog.out1[st];
            }
        }
    }

    StateSet next_set{};
    uint32_t acc = compute_epsilon_closure(prog, next_set, next_seeds, seed_cnt);
    uint32_t next_dfa = intern_dfa_state(cache, next_set, acc);
    waf_dfa_set_trans(cur_dfa, ch, next_dfa);
    return next_dfa;
}

WafMatchResult dfa_scan_buffer(const NfaProgram &prog, DfaCache &cache, const char *buf, uint32_t len) {
    uint32_t dfa = cache.start_dfa;
    uint32_t matched = waf_dfa_get_accept(dfa);

    for (uint32_t i = 0; i < len; i++) {
        uint8_t ch = (uint8_t)buf[i];
        uint32_t next = waf_dfa_step_fast(dfa, ch);
        if (next == 0xFFFFFFFFu) {
            cache.misses++;
            next = slow_nfa_step_and_cache(prog, cache, dfa, ch);
        } else {
            cache.hits++;
        }
        dfa = next;
        matched |= waf_dfa_get_accept(dfa);
    }

    return {matched, len, cache.state_count};
}
