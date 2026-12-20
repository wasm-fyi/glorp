module earley;

Grammar g_grammar;
Chart g_chart;

fn ulong mix64(ulong h, ulong v) @inline {
    ulong x = (h ^ v) * 1099511628211UL;
    return x ^ (x >> 31);
}

fn ulong hash_outcome(ulong h, ParseOutcome o) {
    ulong acc = mix64(h, o.accepted ? 1UL : 0UL);
    acc = mix64(acc, o.parse_count);
    acc = mix64(acc, o.tree_hash);
    acc = mix64(acc, ((ulong)o.total_items << 32) | (ulong)o.total_packed);
    return acc;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037UL;

    // 1. Left-recursive arithmetic grammar with unary Sign -> eps
    build_arith_grammar(&g_grammar);
    if ((g_grammar.nullable_mask & (1UL << (35 - NT_BASE))) == 0) return 0xDEAD0001UL;
    if ((g_grammar.nullable_mask & (1UL << (32 - NT_BASE))) != 0) return 0xDEAD0002UL;

    // -id + (id * +id - id) / id
    uint[13] arith1 = { 3, 1, 2, 6, 1, 4, 2, 1, 3, 1, 7, 5, 1 };
    ParseOutcome o1 = earley_parse(&g_grammar, &g_chart, arith1[..]);
    if (!o1.accepted || o1.parse_count != 1) return 0xDEAD0003UL;
    h = hash_outcome(h, o1);

    // ((id+id)*id - -id/(id+id))
    uint[16] arith2 = { 6, 6, 1, 2, 1, 7, 4, 1, 3, 3, 1, 5, 6, 1, 2, 1 }; // missing closing ')' -> must reject!
    ParseOutcome o2_bad = earley_parse(&g_grammar, &g_chart, arith2[..]);
    if (o2_bad.accepted) return 0xDEAD0004UL;
    h = hash_outcome(h, o2_bad);

    uint[18] arith2_ok = { 6, 6, 1, 2, 1, 7, 4, 1, 3, 3, 1, 5, 6, 1, 2, 1, 7, 7 };
    ParseOutcome o2 = earley_parse(&g_grammar, &g_chart, arith2_ok[..]);
    if (!o2.accepted || o2.parse_count != 1) return 0xDEAD0005UL;
    h = hash_outcome(h, o2);

    // 2. Ambiguous dangling-else grammar
    build_dangling_else_grammar(&g_grammar);
    // if id then if id then id = id else id = id -> MUST have exactly 2 parse trees!
    uint[12] dang = { 1, 4, 2, 1, 4, 2, 4, 5, 4, 3, 4, 5 }; // wait: trailing id missing -> invalid
    ParseOutcome od_bad = earley_parse(&g_grammar, &g_chart, dang[..]);
    if (od_bad.accepted) return 0xDEAD0010UL;
    h = hash_outcome(h, od_bad);

    uint[13] dang_ok = { 1, 4, 2, 1, 4, 2, 4, 5, 4, 3, 4, 5, 4 };
    ParseOutcome od = earley_parse(&g_grammar, &g_chart, dang_ok[..]);
    if (!od.accepted || od.parse_count != 2) return 0xDEAD0011UL;
    h = hash_outcome(h, od);

    // Block with empty StmtList `{ }` and nested statements `{ id = id ; if id then { } ; }`
    uint[12] blk = { 6, 4, 5, 4, 8, 1, 4, 2, 6, 7, 8, 7 };
    ParseOutcome oblk = earley_parse(&g_grammar, &g_chart, blk[..]);
    if (!oblk.accepted) return 0xDEAD0012UL;
    h = hash_outcome(h, oblk);

    // 3. Aycock-Horspool indirect nullable chain
    build_nullable_chain_grammar(&g_grammar);
    // All A, B, C must be nullable, S must NOT be nullable
    if ((g_grammar.nullable_mask & 0b1111UL) != 0b1110UL) return 0xDEAD0020UL;

    uint[1] nc1 = { 4 }; // "d"
    ParseOutcome onc1 = earley_parse(&g_grammar, &g_chart, nc1[..]);
    if (!onc1.accepted) return 0xDEAD0021UL;
    h = hash_outcome(h, onc1);

    uint[4] nc2 = { 1, 2, 3, 4 }; // "abcd"
    ParseOutcome onc2 = earley_parse(&g_grammar, &g_chart, nc2[..]);
    if (!onc2.accepted) return 0xDEAD0022UL;
    h = hash_outcome(h, onc2);

    uint[2] nc3 = { 3, 4 }; // "cd"
    ParseOutcome onc3 = earley_parse(&g_grammar, &g_chart, nc3[..]);
    if (!onc3.accepted) return 0xDEAD0023UL;
    h = hash_outcome(h, onc3);

    uint[2] nc_bad = { 4, 4 }; // "dd"
    ParseOutcome onc_bad = earley_parse(&g_grammar, &g_chart, nc_bad[..]);
    if (onc_bad.accepted) return 0xDEAD0024UL;
    h = hash_outcome(h, onc_bad);

    // 4. Catalan ambiguous grammar S -> S S | a (Catalan numbers C_{n-1})
    build_catalan_grammar(&g_grammar);
    uint[8] aaa = { 1, 1, 1, 1, 1, 1, 1, 1 };
    ulong[8] catalans = { 1, 1, 2, 5, 14, 42, 132, 429 };
    for (uint len = 1; len <= 8; len++) {
        ParseOutcome oc = earley_parse(&g_grammar, &g_chart, aaa[:len]);
        if (!oc.accepted || oc.parse_count != catalans[len - 1]) {
            return 0xDEAD0030UL + (ulong)len;
        }
        h = hash_outcome(h, oc);
    }

    return h;
}
