#include "nbe.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

typedef struct {
    const char *lhs;
    const char *rhs;
    const char *free_vars[4];
    uint32_t free_count;
} EquivTest;

static const char *CHURCH_PRELUDE =
    "let zero = (\\f x. x) in "
    "let one = (\\f x. f x) in "
    "let two = (\\f x. f (f x)) in "
    "let three = (\\f x. f (f (f x))) in "
    "let four = (\\f x. f (f (f (f x)))) in "
    "let five = (\\f x. f (f (f (f (f x))))) in "
    "let six = (\\f x. f (f (f (f (f (f x)))))) in "
    "let succ = (\\n f x. f (n f x)) in "
    "let add = (\\m n f x. m f (n f x)) in "
    "let mul = (\\m n f. m (n f)) in "
    "let pow = (\\b e. e b) in "
    "let true = (\\t f. t) in "
    "let false = (\\t f. f) in "
    "let pair = (\\a b sel. sel a b) in "
    "let fst = (\\p. p true) in "
    "let snd = (\\p. p false) in "
    "let pred = (\\n. fst (n (\\p. pair (snd p) (succ (snd p))) (pair zero zero))) in "
    "let S = (\\x y z. x z (y z)) in "
    "let K = (\\x y. x) in "
    "let I = (\\x. x) in ";

static uint64_t run_nbe_pair(
    TermArena *in_arena,
    FlatTerm *out_a,
    FlatTerm *out_b,
    const char *expr_a,
    const char *expr_b,
    const char *const *free_vars,
    uint32_t free_count,
    uint32_t *pass_count
) {
    in_arena->count = 0;
    int32_t root_a = parse_lambda_term(in_arena, expr_a, free_vars, free_count);
    int32_t root_b = parse_lambda_term(in_arena, expr_b, free_vars, free_count);

    int32_t cnt_a = 0, cnt_b = 0;
    int32_t nf_a = gc_nbe_normalize(in_arena->nodes, root_a, (int32_t)free_count, out_a, 8192, &cnt_a);
    int32_t nf_b = gc_nbe_normalize(in_arena->nodes, root_b, (int32_t)free_count, out_b, 8192, &cnt_b);

    int eq = terms_alpha_equal(out_a, nf_a, out_b, nf_b);
    if (eq && nf_a >= 0 && nf_b >= 0) {
        (*pass_count)++;
    }
    uint64_t ha = hash_normal_form(out_a, nf_a);
    uint64_t hb = hash_normal_form(out_b, nf_b);
    uint64_t rec[4] = { ha, hb, (uint64_t)cnt_a, (uint64_t)eq };
    return XXH64(rec, sizeof(rec), 0x4E424533ULL);
}

static void build_with_prelude(char *dst, size_t cap, const char *body) {
    size_t plen = strlen(CHURCH_PRELUDE);
    size_t blen = strlen(body);
    if (plen + blen + 1 > cap) return;
    memcpy(dst, CHURCH_PRELUDE, plen);
    memcpy(dst + plen, body, blen + 1);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    TermArena in_arena;
    term_arena_init(&in_arena, 16384);
    FlatTerm *out_a = (FlatTerm *)glorp_malloc(8192 * sizeof(FlatTerm));
    FlatTerm *out_b = (FlatTerm *)glorp_malloc(8192 * sizeof(FlatTerm));
    char *buf_a = (char *)glorp_malloc(4096);
    char *buf_b = (char *)glorp_malloc(4096);

    static const EquivTest church_tests[] = {
        { "add two three", "five", {0}, 0 },
        { "mul two three", "six", {0}, 0 },
        { "pow two two", "four", {0}, 0 },
        { "pred (succ (succ three))", "four", {0}, 0 },
        { "add (mul two two) (pred three)", "six", {0}, 0 },
        { "S K K", "I", {0}, 0 },
        { "(\\x. f x)", "f", {"f"}, 1 },
        { "(\\x y. g (I x) y)", "g", {"g"}, 1 },
        { "(\\h x. f (h (\\y. g y x)))", "(\\h x. f (h (g x)))", {"f", "g"}, 2 },
        { "S (K (S I)) K x y", "y (x y)", {"x", "y"}, 2 },
        { "(\\x. x x) (\\y z. z)", "\\z. z", {0}, 0 },
        { "fst (pair (add one two) (mul three four))", "three", {0}, 0 },
        { "snd (pair zero (pow three two))", "add four five", {0}, 0 },
    };

    uint64_t acc = 0xcbf29ce484222325ULL;
    uint32_t passed = 0;
    uint32_t total = (uint32_t)(sizeof(church_tests) / sizeof(church_tests[0]));

    for (uint32_t i = 0; i < total; i++) {
        build_with_prelude(buf_a, 4096, church_tests[i].lhs);
        build_with_prelude(buf_b, 4096, church_tests[i].rhs);
        uint64_t h = run_nbe_pair(
            &in_arena, out_a, out_b,
            buf_a, buf_b,
            church_tests[i].free_vars, church_tests[i].free_count,
            &passed
        );
        acc = glorp_fnv1a64_u64(acc, h);
    }

    /* Additional stress tests: iterated Church exponentiation and deep open normal forms */
    static const char *open_stress[] = {
        "(\\m n f x. m (n f) x) (\\f x. f (f (f x))) (\\f x. f (f x))",
        "(\\x y z. x (y z)) (\\a. f (a u)) (\\b. g b v) w",
        "(\\f. (\\x. f (x x)) (\\x. x)) (\\y. h y z)",
        "(\\p q. p (\\a b. b a) q) (\\s. s u v) (\\x y. g y x)"
    };
    static const char *stress_free[] = {"f", "g", "h", "u", "v", "w", "z"};

    for (uint32_t i = 0; i < 4; i++) {
        in_arena.count = 0;
        int32_t root = parse_lambda_term(&in_arena, open_stress[i], stress_free, 7);
        int32_t cnt1 = 0, cnt2 = 0;
        int32_t nf1 = gc_nbe_normalize(in_arena.nodes, root, 7, out_a, 8192, &cnt1);
        /* Idempotency of NbE: normalizing an already-normal term yields identical AST */
        int32_t nf2 = gc_nbe_normalize(out_a, nf1, 7, out_b, 8192, &cnt2);
        int idem = terms_alpha_equal(out_a, nf1, out_b, nf2);
        if (idem && nf1 >= 0) passed++;
        acc = glorp_fnv1a64_u64(acc, hash_normal_form(out_a, nf1));
        acc = glorp_fnv1a64_u64(acc, (uint64_t)cnt1);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)idem);
    }

    acc = glorp_fnv1a64_u64(acc, passed);
    return acc;
}
