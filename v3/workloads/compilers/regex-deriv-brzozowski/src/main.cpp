#include "regex_ast.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

struct RegexCase {
    const char *pattern;
    const char *samples[6];
    uint8_t expected[6];
};

static const RegexCase kCases[] = {
    {
        /* C block comment excluding inner star-slash */
        "/\\*(~(.*\\*/.*))\\*/",
        { "/*hello*/", "/**/", "/* a * b / c */", "/*a*/b*/", "/*unclosed", "/*" },
        { 1, 1, 1, 0, 0, 0 }
    },
    {
        /* Identifier excluding reserved keywords */
        "[a-z][a-z0-9_]*&~(if|else|while|let|match)",
        { "foo_1", "ifx", "if", "while", "let", "x0" },
        { 1, 1, 0, 0, 0, 1 }
    },
    {
        /* Password rule: alphanumeric >=1 digit AND >=1 uppercase AND no spaces */
        "([a-zA-Z0-9]+)&(.*[0-9].*)&(.*[A-Z].*)",
        { "Pass9", "A1", "password9", "PASS", "Pass 9", "9Z" },
        { 1, 1, 0, 0, 0, 1 }
    },
    {
        /* Binary strings containing "101" and NOT containing "00" */
        "([01]*101[01]*)&~([01]*00[01]*)",
        { "101", "11011", "1010", "1001", "00101", "111" },
        { 1, 1, 1, 0, 0, 0 }
    }
};

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    re::RegexArena arena;
    arena.init(16384);

    re::DFA *dfa = (re::DFA *)glorp_malloc(sizeof(re::DFA));
    re::DFA *dfa2 = (re::DFA *)glorp_malloc(sizeof(re::DFA));
    re::DFA *diff_dfa = (re::DFA *)glorp_malloc(sizeof(re::DFA));

    uint64_t acc = 0xcbf29ce484222325ULL;
    uint32_t total_ok = 0;

    for (uint32_t ci = 0; ci < 4; ci++) {
        uint32_t root = re::parse_extended_regex(arena, kCases[ci].pattern);
        re::compile_minimal_dfa(arena, root, *dfa);

        acc = glorp_fnv1a64_u64(acc, re::hash_dfa_canonical(*dfa));

        for (uint32_t si = 0; si < 6; si++) {
            const char *s = kCases[ci].samples[si];
            uint32_t len = (uint32_t)strlen(s);
            bool dfa_m = dfa->match(s, len);
            int32_t gc_m = gc_regex_match(arena.nodes, (int32_t)root, s, (int32_t)len);
            if ((dfa_m ? 1 : 0) == kCases[ci].expected[si] && (gc_m ? 1 : 0) == (dfa_m ? 1 : 0)) {
                total_ok++;
            }
            acc = glorp_fnv1a64_u64(acc, (uint64_t)((dfa_m ? 1u : 0u) | ((gc_m ? 1u : 0u) << 1)));
        }
    }

    /* Algebraic equivalence checks via minimal DFA state-count & canonical hash:
     * 1) De Morgan: ~(a|b) == (~a)&(~b)
     * 2) Star idempotence: (a*b*)* == (a|b)*
     */
    struct EqPair { const char *lhs; const char *rhs; };
    static const EqPair eqs[] = {
        { "~([ab]|[bc])", "(~[ab])&(~[bc])" },
        { "(a*b*)*", "(a|b)*" },
        { "a+&a*", "a+" },
    };
    for (uint32_t ei = 0; ei < 3; ei++) {
        uint32_t r1 = re::parse_extended_regex(arena, eqs[ei].lhs);
        uint32_t r2 = re::parse_extended_regex(arena, eqs[ei].rhs);
        re::compile_minimal_dfa(arena, r1, *dfa);
        re::compile_minimal_dfa(arena, r2, *dfa2);
        /* Verify symmetric difference (r1 & ~r2) | (~r1 & r2) accepts nothing! */
        uint32_t sym_diff = arena.mk_alt(
            arena.mk_and(r1, arena.mk_not(r2)),
            arena.mk_and(arena.mk_not(r1), r2)
        );
        re::compile_minimal_dfa(arena, sym_diff, *diff_dfa);
        bool empty_diff = true;
        for (uint32_t st = 0; st < diff_dfa->num_states; st++) {
            if (diff_dfa->accepting[st]) empty_diff = false;
        }
        if (empty_diff && dfa->num_states == dfa2->num_states) {
            total_ok++;
        }
        acc = glorp_fnv1a64_u64(acc, re::hash_dfa_canonical(*dfa));
        acc = glorp_fnv1a64_u64(acc, re::hash_dfa_canonical(*dfa2));
        acc = glorp_fnv1a64_u64(acc, empty_diff ? 1ULL : 0ULL);
    }

    acc = glorp_fnv1a64_u64(acc, total_ok);
    return XXH64(&acc, sizeof(acc), 0x52454758ULL);
}
