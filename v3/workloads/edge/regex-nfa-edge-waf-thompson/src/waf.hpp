#ifndef WAF_HPP
#define WAF_HPP

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

extern "C" {
void waf_arenas_reset(void);
void waf_nfa_write_state(uint32_t idx, uint32_t op, uint32_t lo, uint32_t hi,
                         int32_t out1, int32_t out2, uint32_t rule_mask);
void waf_nfa_read_state(uint32_t idx, uint32_t *out_packed);
void waf_dfa_init_state(uint32_t dfa_id, const uint64_t *bitset4, uint32_t accept_mask);
void waf_dfa_set_trans(uint32_t dfa_id, uint32_t byte_val, uint32_t next_dfa_id);
uint32_t waf_dfa_step_fast(uint32_t dfa_id, uint32_t byte_val);
uint32_t waf_dfa_get_accept(uint32_t dfa_id);
uint64_t waf_dfa_bitset_eq(uint32_t dfa_id, const uint64_t *bitset4);
}

enum NfaOp : uint32_t {
    OP_CHAR = 1,
    OP_RANGE = 2,
    OP_ANY = 3,
    OP_SPLIT = 4,
    OP_MATCH = 5,
    OP_CLASS = 6,
};

struct CharClass256 {
    uint64_t words[4];
    void set(uint8_t c) { words[c >> 6] |= (1ULL << (c & 63u)); }
    bool test(uint8_t c) const { return (words[c >> 6] >> (c & 63u)) & 1ULL; }
    void invert() {
        for (int i = 0; i < 4; i++) words[i] = ~words[i];
    }
};

static constexpr uint32_t MAX_NFA_STATES = 512u;
static constexpr uint32_t MAX_DFA_STATES = 460u;
static constexpr uint32_t MAX_CLASSES    = 64u;

struct NfaProgram {
    uint32_t state_count;
    int32_t root_state;
    uint32_t class_count;
    CharClass256 classes[MAX_CLASSES];
    uint32_t ops[MAX_NFA_STATES];
    uint32_t lo[MAX_NFA_STATES];
    uint32_t hi[MAX_NFA_STATES];
    int32_t out1[MAX_NFA_STATES];
    int32_t out2[MAX_NFA_STATES];
    uint32_t rule_mask[MAX_NFA_STATES];
};

struct DfaCache {
    uint32_t state_count;
    uint32_t start_dfa;
    uint64_t state_hashes[MAX_DFA_STATES];
    uint64_t state_bitsets[MAX_DFA_STATES][8];
    uint64_t hits;
    uint64_t misses;
};

struct WafRule {
    uint32_t id;
    const char *name;
    const char *pattern;
    bool case_insensitive;
};

struct WafMatchResult {
    uint32_t matched_rule_mask;
    uint32_t bytes_scanned;
    uint32_t dfa_states_used;
};

void nfa_program_init(NfaProgram &prog);
bool compile_waf_rules(NfaProgram &prog, const WafRule *rules, uint32_t num_rules);
void dfa_cache_init(DfaCache &cache, const NfaProgram &prog);
WafMatchResult dfa_scan_buffer(const NfaProgram &prog, DfaCache &cache, const char *buf, uint32_t len);

uint32_t get_waf_rules(const WafRule **out_rules);
uint32_t get_http_corpus(const char ***out_reqs, const uint32_t **out_lens);

#endif
