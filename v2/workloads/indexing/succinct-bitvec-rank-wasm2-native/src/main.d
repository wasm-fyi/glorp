module main;

import bitops;
import rank9;

extern(C) @nogc nothrow:

private __gshared Rank9Index g_idx;

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e37_79b9_7f4a_7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58_476d_1ce4_e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d0_49bb_1331_11ebUL;
    return z ^ (z >> 31);
}

private ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1_099_511_628_211UL;
    return h;
}

private bool verify_kat() {
    // Small 1000-bit non-aligned pattern verified against brute-force bit scan
    enum uint N = 1000;
    rank9_init(&g_idx, N);
    ulong rng = 0x1234_5678_9ABC_DEF0UL;
    uint words = (N + 63) / 64;
    for (uint w = 0; w < words; w++) {
        rank9_set_word(&g_idx, w, splitmix64(&rng));
    }
    rank9_build(&g_idx);

    ulong brute_rank = 0;
    for (uint pos = 0; pos <= N; pos++) {
        if (rank9_rank1(&g_idx, pos) != brute_rank) return false;
        if (rank9_rank0(&g_idx, pos) != cast(ulong)pos - brute_rank) return false;
        if (pos < N) {
            ulong bit = (g_idx.words[pos >> 6] >> (pos & 63)) & 1UL;
            if (bit != 0) {
                if (rank9_select1(&g_idx, brute_rank) != pos) return false;
                brute_rank++;
            }
        }
    }
    if (g_idx.total_ones != brute_rank) return false;

    // Verify sparse & dense corner cases (all-ones word, single-bit words)
    rank9_init(&g_idx, 1024);
    for (uint w = 0; w < 16; w++) {
        rank9_set_word(&g_idx, w, (w == 7) ? ~0UL : ((w == 15) ? 0x8000_0000_0000_0001UL : 0UL));
    }
    rank9_build(&g_idx);
    if (g_idx.total_ones != 66) return false;
    if (rank9_select1(&g_idx, 0) != 7 * 64) return false;
    if (rank9_select1(&g_idx, 63) != 7 * 64 + 63) return false;
    if (rank9_select1(&g_idx, 64) != 15 * 64) return false;
    if (rank9_select1(&g_idx, 65) != 15 * 64 + 63) return false;
    if (rank9_rank1(&g_idx, 7 * 64 + 32) != 32) return false;
    if (rank9_rank0(&g_idx, 7 * 64 + 32) != 7 * 64) return false;
    return true;
}

ulong benchmark() {
    if (!verify_kat()) return 0xDEAD_0001UL;

    ulong acc = 14_695_981_039_346_656_037UL;
    ulong rng = 0xCAFE_BABE_2026_1218UL;

    // Benchmark across 4 density regimes: ~50%, ~12.5%, ~1.5%, ~87.5%
    static immutable uint[4] DENSITY_MODES = [0, 1, 2, 3];
    enum uint N = 131_072;

    for (uint round = 0; round < DENSITY_MODES.length; round++) {
        rank9_init(&g_idx, N);
        uint words = N / 64;
        for (uint w = 0; w < words; w++) {
            ulong v = splitmix64(&rng);
            if (round == 1) {
                v &= splitmix64(&rng) & splitmix64(&rng);
            } else if (round == 2) {
                v &= splitmix64(&rng) & splitmix64(&rng) & splitmix64(&rng) & splitmix64(&rng) & splitmix64(&rng);
            } else if (round == 3) {
                v |= splitmix64(&rng) | splitmix64(&rng);
            }
            rank9_set_word(&g_idx, w, v);
        }
        rank9_build(&g_idx);
        acc = fnv1a64(acc, g_idx.total_ones);

        // 4096 rank1/rank0 queries
        for (uint q = 0; q < 4096; q++) {
            uint pos = cast(uint)(splitmix64(&rng) % (N + 1));
            ulong r1 = rank9_rank1(&g_idx, pos);
            ulong r0 = rank9_rank0(&g_idx, pos);
            acc = fnv1a64(acc, (r1 << 32) ^ r0);
        }

        // 2048 select1 queries + round-trip rank1 verification
        if (g_idx.total_ones > 0) {
            for (uint q = 0; q < 2048; q++) {
                ulong k = splitmix64(&rng) % g_idx.total_ones;
                uint idx_pos = rank9_select1(&g_idx, k);
                ulong check = rank9_rank1(&g_idx, idx_pos);
                acc = fnv1a64(acc, (cast(ulong)idx_pos << 24) ^ check);
            }
        }
    }

    return acc;
}
