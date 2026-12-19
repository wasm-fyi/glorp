#ifndef REGEX_AST_HPP
#define REGEX_AST_HPP

#include <stdint.h>
#include <stddef.h>

namespace re {

enum NodeKind : uint32_t {
    RE_EMPTY = 0,
    RE_EPS   = 1,
    RE_CLS   = 2,
    RE_ALT   = 3,
    RE_SEQ   = 4,
    RE_STAR  = 5,
    RE_AND   = 6,
    RE_NOT   = 7,
};

struct CharSet {
    uint32_t w[4]; // 128-bit ASCII bitset

    bool contains(uint8_t c) const {
        if (c >= 128) return false;
        return ((w[c >> 5] >> (c & 31)) & 1u) != 0;
    }
    void set(uint8_t c) {
        if (c < 128) w[c >> 5] |= (1u << (c & 31));
    }
    void set_range(uint8_t lo, uint8_t hi) {
        for (uint32_t c = lo; c <= hi && c < 128; c++) set((uint8_t)c);
    }
    bool empty() const {
        return (w[0] | w[1] | w[2] | w[3]) == 0;
    }
    bool full() const {
        return w[0] == 0xffffffffu && w[1] == 0xffffffffu &&
               w[2] == 0xffffffffu && w[3] == 0xffffffffu;
    }
    void invert_ascii() {
        w[0] = ~w[0]; w[1] = ~w[1]; w[2] = ~w[2]; w[3] = ~w[3];
    }
    bool operator==(const CharSet &o) const {
        return w[0] == o.w[0] && w[1] == o.w[1] && w[2] == o.w[2] && w[3] == o.w[3];
    }
};

/* Layout MUST match src/gc_regex.wat (24 bytes) */
struct FlatNode {
    uint32_t kind;
    uint32_t lhs;
    uint32_t rhs;
    uint32_t nullable;
    uint32_t w2;
    uint32_t w3;
};

struct RegexArena {
    FlatNode *nodes;
    uint32_t count;
    uint32_t cap;
    uint32_t id_empty;
    uint32_t id_eps;
    uint32_t id_any;
    uint32_t id_sigma_star;

    // Open-addressed hash-consing table
    uint32_t *ht;
    uint32_t ht_mask;

    void init(uint32_t max_nodes);
    uint32_t intern(const FlatNode &n);
    uint32_t mk_cls(const CharSet &cs);
    uint32_t mk_alt(uint32_t a, uint32_t b);
    uint32_t mk_seq(uint32_t a, uint32_t b);
    uint32_t mk_star(uint32_t a);
    uint32_t mk_and(uint32_t a, uint32_t b);
    uint32_t mk_not(uint32_t a);
    uint32_t deriv(uint32_t r, uint8_t c);
    bool is_nullable(uint32_t r) const { return nodes[r].nullable != 0; }
};

struct DFA {
    static constexpr uint32_t MAX_STATES = 256;
    static constexpr uint32_t MAX_CLASSES = 32;
    uint32_t num_states;
    uint32_t num_classes;
    uint32_t start_state;
    uint8_t char_to_class[128];
    uint8_t class_rep[MAX_CLASSES];
    uint16_t trans[MAX_STATES][MAX_CLASSES];
    uint8_t accepting[MAX_STATES];

    bool match(const char *s, uint32_t len) const;
};

uint32_t parse_extended_regex(RegexArena &arena, const char *src);
void compile_minimal_dfa(RegexArena &arena, uint32_t root, DFA &out_dfa);
uint64_t hash_dfa_canonical(const DFA &dfa);

} // namespace re

extern "C" int32_t gc_regex_match(const re::FlatNode *nodes, int32_t root_idx, const char *str_ptr, int32_t str_len);

#endif
