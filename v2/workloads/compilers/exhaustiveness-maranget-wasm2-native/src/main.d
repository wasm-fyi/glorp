module main;
import types;
import pattern;
import maranget;
import suite;

extern(C) @nogc nothrow:

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memmove(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

private __gshared TypeRegistry g_reg;
private __gshared PatArena g_arena;
private __gshared MatchCase[40] g_cases;

private ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

ulong benchmark() {
    init_type_registry(&g_reg);
    arena_reset(&g_arena);

    int n_cases = build_match_suite(&g_arena, &g_cases[0], 40);
    ulong h = 14695981039346656037UL;

    for (int i = 0; i < n_cases; i++) {
        const(MatchCase)* mc = &g_cases[i];
        MatchReport rep = analyze_match(&g_reg, &g_arena, mc.type_id, &mc.arms[0], mc.n_arms);

        if (rep.invalid || rep.is_exhaustive != mc.expect_exhaustive || rep.redundant_count < mc.min_redundant) {
            return 0;
        }

        h = fnv64(h, cast(ulong)i);
        h = fnv64(h, rep.is_exhaustive ? 1UL : 0UL);
        h = fnv64(h, cast(ulong)rep.redundant_count);
        h = fnv64(h, rep.redundant_mask);
        h = fnv64(h, cast(ulong)rep.witness_count);
        for (int w = 0; w < rep.witness_count; w++) {
            h = hash_pat(&g_arena, rep.witnesses[w], h);
        }
    }

    return h;
}
