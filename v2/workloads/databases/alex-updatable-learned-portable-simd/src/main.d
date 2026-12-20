module main;

import alex_types;
import alex_tree;

private ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private void quicksort_pairs(long* keys, ulong* vals, int lo, int hi) {
    if (lo >= hi) return;
    long pivot = keys[lo + ((hi - lo) >> 1)];
    int i = lo;
    int j = hi;
    while (i <= j) {
        while (keys[i] < pivot) i++;
        while (keys[j] > pivot) j--;
        if (i <= j) {
            long tk = keys[i]; keys[i] = keys[j]; keys[j] = tk;
            ulong tv = vals[i]; vals[i] = vals[j]; vals[j] = tv;
            i++;
            j--;
        }
    }
    if (lo < j) quicksort_pairs(keys, vals, lo, j);
    if (i < hi) quicksort_pairs(keys, vals, i, hi);
}

extern (C) ulong benchmark() {
    glorp_heap_reset();

    enum int INIT_N = 6000;
    enum int INS_N = 6000;
    enum int TOTAL_N = INIT_N + INS_N;

    long* all_keys = cast(long*)glorp_malloc(cast(size_t)TOTAL_N * long.sizeof);
    ulong* all_vals = cast(ulong*)glorp_malloc(cast(size_t)TOTAL_N * ulong.sizeof);
    long* init_keys = cast(long*)glorp_malloc(cast(size_t)INIT_N * long.sizeof);
    ulong* init_vals = cast(ulong*)glorp_malloc(cast(size_t)INIT_N * ulong.sizeof);

    // Generate piecewise-nonlinear + skewed keys (forces expansions, sideways & downwards splits)
    ulong rng = 0x414c45585f445f33UL;
    for (int i = 0; i < TOTAL_N; i++) {
        long base;
        if (i < 4000) {
            base = cast(long)i * 19L + cast(long)(splitmix64(rng) & 7UL);
        } else if (i < 8000) {
            long x = cast(long)(i - 4000);
            base = 100000L + x * x / 4L + cast(long)(splitmix64(rng) & 15UL);
        } else {
            // Dense hot-spot cluster forcing sideways + downwards model splits
            base = 5000000L + cast(long)(splitmix64(rng) % 50000UL) * 3L + cast(long)(i % 3);
        }
        all_keys[i] = (base << 14) | cast(long)i; // Guarantee strict uniqueness
        all_vals[i] = splitmix64(rng) ^ (cast(ulong)i * 0x100000001b3UL);
    }

    memcpy(init_keys, all_keys, cast(size_t)INIT_N * long.sizeof);
    memcpy(init_vals, all_vals, cast(size_t)INIT_N * ulong.sizeof);
    quicksort_pairs(init_keys, init_vals, 0, INIT_N - 1);

    AlexIndex idx;
    idx.init_index();
    idx.bulk_load(init_keys, init_vals, INIT_N);

    ulong acc = 0x67452301efcdab89UL;

    // Interleaved dynamic inserts (out-of-distribution hot spots) + point lookups
    for (int i = INIT_N; i < TOTAL_N; i++) {
        idx.insert(all_keys[i], all_vals[i]);
        if ((i & 3) == 0) {
            int probe = (i * 37) % (i + 1);
            ulong got = 0;
            if (!idx.lookup(all_keys[probe], got) || got != all_vals[probe]) {
                return 0xdead0001UL;
            }
            acc = (acc * 1099511628211UL) ^ got;
        }
    }

    // Verify all 12,000 keys are present with exact payloads
    for (int i = 0; i < TOTAL_N; i++) {
        ulong got = 0;
        if (!idx.lookup(all_keys[i], got) || got != all_vals[i]) {
            return 0xdead0002UL | (cast(ulong)i << 16);
        }
        if ((i & 31) == 0) {
            acc ^= got;
        }
    }

    // Verify range scans across gapped arrays
    for (int q = 0; q < 120; q++) {
        int a = (q * 97) % TOTAL_N;
        int b = a + 40;
        if (b >= TOTAL_N) b = TOTAL_N - 1;
        long lo = all_keys[a] < all_keys[b] ? all_keys[a] : all_keys[b];
        long hi = all_keys[a] > all_keys[b] ? all_keys[a] : all_keys[b];
        ulong rsum = 0;
        int rcnt = idx.range_scan(lo, hi, rsum);
        acc = (acc * 1099511628211UL) ^ rsum ^ cast(ulong)rcnt;
    }

    // Verify full RMI structural sortedness & non-overlapping leaf key bounds
    int verified_keys = 0;
    ulong tree_hash = 0xcbf29ce484222325UL;
    if (!idx.verify_tree(verified_keys, tree_hash) || verified_keys != TOTAL_N) {
        return 0xdead0003UL;
    }

    acc ^= tree_hash;
    acc ^= XXH64(&idx.stats, AlexStats.sizeof, acc);
    acc ^= idx.stats.num_expansions ^ (idx.stats.num_sideways_splits << 12) ^ (idx.stats.num_downwards_splits << 24);
    return acc;
}
