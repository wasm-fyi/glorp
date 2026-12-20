module main;

import dat;
import dict_gen;

extern(C) @nogc nothrow:

private __gshared DoubleArrayTrie g_dat;
private __gshared DictCorpus g_corpus;

private ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1_099_511_628_211UL;
    return h;
}

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e37_79b9_7f4a_7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58_476d_1ce4_e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d0_49bb_1331_11ebUL;
    return z ^ (z >> 31);
}

private bool verify_kat() {
    dat_init(&g_dat);

    static immutable string[7] words = ["a", "ab", "abc", "abd", "b", "ba", "bat"];
    for (int i = 0; i < 7; i++) {
        if (!dat_insert(&g_dat, cast(const(ubyte)*)words[i].ptr, cast(uint)words[i].length, (i + 1) * 100)) {
            return false;
        }
    }
    for (int i = 0; i < 7; i++) {
        int got = dat_lookup(&g_dat, cast(const(ubyte)*)words[i].ptr, cast(uint)words[i].length);
        if (got != (i + 1) * 100) return false;
    }
    if (dat_lookup(&g_dat, cast(const(ubyte)*)"abx".ptr, 3) != -1) return false;
    if (dat_lookup(&g_dat, cast(const(ubyte)*)"ba".ptr, 2) != 600) return false;

    int[8] p_vals;
    uint[8] p_lens;
    uint n_pref = dat_common_prefix_search(&g_dat, cast(const(ubyte)*)"abcd".ptr, 4, p_vals.ptr, p_lens.ptr, 8);
    if (n_pref != 3) return false; // "a", "ab", "abc"
    if (p_vals[0] != 100 || p_vals[1] != 200 || p_vals[2] != 300) return false;
    if (p_lens[0] != 1 || p_lens[1] != 2 || p_lens[2] != 3) return false;

    return true;
}

ulong benchmark() {
    if (!verify_kat()) return 0xDEAD_0001UL;

    uint static_cnt = 0;
    generate_corpus(&g_corpus, &static_cnt);

    if (!dat_build_sorted(&g_dat, g_corpus.entries.ptr, static_cnt)) {
        return 0xDEAD_0002UL;
    }

    // Dynamically insert remaining words to exercise Aoe node relocation
    for (uint i = static_cnt; i < g_corpus.count; i++) {
        if (!dat_insert(&g_dat, g_corpus.entries[i].ptr, g_corpus.entries[i].len, g_corpus.entries[i].val)) {
            return 0xDEAD_0003UL;
        }
    }

    // Verify every single inserted key resolves to its exact value
    ulong acc = 14_695_981_039_346_656_037UL;
    acc = fnv1a64(acc, g_dat.num_keys);
    acc = fnv1a64(acc, cast(ulong)g_dat.max_used);
    acc = fnv1a64(acc, g_dat.num_relocations);

    for (uint i = 0; i < g_corpus.count; i++) {
        int got = dat_lookup(&g_dat, g_corpus.entries[i].ptr, g_corpus.entries[i].len);
        if (got != g_corpus.entries[i].val) {
            return 0xDEAD_0004UL;
        }
        acc = fnv1a64(acc, cast(ulong)got);
    }

    // Perform prefix searches over concatenated text stream and negative lookups
    int[16] p_vals;
    uint[16] p_lens;
    ulong rng = 0x2026_1218_CAFE_0006UL;
    ubyte[64] probe;

    for (uint q = 0; q < 2000; q++) {
        uint idx = cast(uint)(splitmix64(&rng) % g_corpus.count);
        const KeySlice* k = &g_corpus.entries[idx];
        uint n_pref = dat_common_prefix_search(&g_dat, k.ptr, k.len, p_vals.ptr, p_lens.ptr, 16);
        acc = fnv1a64(acc, n_pref);
        for (uint j = 0; j < n_pref && j < 16; j++) {
            acc = fnv1a64(acc, (cast(ulong)p_vals[j] << 16) ^ p_lens[j]);
        }

        // Negative probe (mutate last char)
        uint plen = (k.len < 64) ? k.len : 63;
        for (uint j = 0; j < plen; j++) probe[j] = k.ptr[j];
        probe[plen - 1] = cast(ubyte)'Z';
        int neg = dat_lookup(&g_dat, probe.ptr, plen);
        acc = fnv1a64(acc, cast(ulong)cast(long)neg);
    }

    return acc;
}
