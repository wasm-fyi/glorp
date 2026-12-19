module main;

import ef_types;
import bitvec64;
import elias_fano;

extern (C) @nogc nothrow:

private ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private ulong fnv_mix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

private ulong ref_lower_bound(const(ulong)* arr, ulong n, ulong key) {
    ulong lo = 0;
    ulong hi = n;
    while (lo < hi) {
        ulong mid = lo + ((hi - lo) >> 1);
        if (arr[mid] < key) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo;
}

private ulong test_dataset(ulong* seq, ulong n, ulong universe, ulong* scratch_dec, ulong* rng, ulong checksum) {
    EliasFano ef;
    ulong exn = 0;
    if (!ef_build(&ef, seq, n, universe, &exn)) {
        return checksum ^ 0xDEAD0001UL;
    }

    // 1. Full sequential decode and exact byte-level XXH64 comparison
    ef_decode_all(&ef, scratch_dec);
    ulong h_orig = XXH64(seq, n * ulong.sizeof, 0x123456789ABCDEF0UL);
    ulong h_dec = XXH64(scratch_dec, n * ulong.sizeof, 0x123456789ABCDEF0UL);
    if (h_orig != h_dec) {
        return checksum ^ 0xDEAD0002UL;
    }
    checksum = fnv_mix(checksum, h_dec);
    checksum = fnv_mix(checksum, ef_total_bits(&ef));
    checksum = fnv_mix(checksum, cast(ulong)ef.l);

    // 2. Random O(1) access verification (2,048 queries)
    for (ulong q = 0; q < 2048; q++) {
        ulong idx = splitmix64(rng) % n;
        if (ef_checked_access_exn(idx, n) != 1UL) {
            return checksum ^ 0xDEAD0003UL;
        }
        ulong got = ef_access(&ef, idx);
        if (got != seq[idx]) {
            return checksum ^ 0xDEAD0004UL;
        }
        checksum = fnv_mix(checksum, got ^ (idx * 0x9e3779b97f4a7c15UL));
    }

    // 3. Succinct next_geq predecessor/successor queries (1,024 queries)
    for (ulong q = 0; q < 1024; q++) {
        ulong key;
        if ((q & 3UL) == 0) {
            key = seq[splitmix64(rng) % n];
        } else if ((q & 3UL) == 1) {
            key = seq[splitmix64(rng) % n] + (splitmix64(rng) & 127UL);
        } else if ((q & 3UL) == 2) {
            key = seq[n - 1] + 17UL; // beyond end -> miss
        } else {
            key = (seq[0] > 5) ? (seq[0] - 5UL) : 0UL;
        }

        ulong ref_idx = ref_lower_bound(seq, n, key);
        ulong got_idx = 0;
        ulong got_val = 0;
        bool found = ef_next_geq(&ef, key, &got_idx, &got_val);

        if (ref_idx == n) {
            if (found) return checksum ^ 0xDEAD0005UL;
            checksum = fnv_mix(checksum, 0xFFFFFFFFFFFFFFFFUL ^ key);
        } else {
            if (!found || got_val != seq[ref_idx]) {
                return checksum ^ 0xDEAD0006UL;
            }
            // Note: when duplicates exist, seq[got_idx] == seq[ref_idx]
            if (ef_access(&ef, got_idx) != got_val) {
                return checksum ^ 0xDEAD0007UL;
            }
            checksum = fnv_mix(checksum, got_val ^ (got_idx << 32));
        }
    }

    return checksum;
}

export ulong benchmark() {
    glorp_heap_reset();

    ulong rng = 0xEF64_2026_1218_0001UL;
    ulong checksum = 0xCBF29CE484222325UL;

    // Confirm we are running in memory64 (8-byte pointers)
    checksum = fnv_mix(checksum, (void*).sizeof);

    // Dataset 1: Inverted docID postings (n = 32768, clustered gaps)
    {
        enum ulong N1 = 32768;
        ulong* seq = cast(ulong*)glorp_malloc(N1 * ulong.sizeof);
        ulong* dec = cast(ulong*)glorp_malloc(N1 * ulong.sizeof);
        ulong cur = 17UL;
        for (ulong i = 0; i < N1; i++) {
            ulong r = splitmix64(&rng);
            ulong gap = ((i & 31UL) < 24UL) ? (1UL + (r & 7UL)) : (32UL + (r & 1023UL));
            cur += gap;
            seq[i] = cur;
        }
        ulong univ1 = cur + 1024UL;
        checksum = test_dataset(seq, N1, univ1, dec, &rng, checksum);
    }

    // Dataset 2: 64-bit Parquet/SSTable file offset directory (n = 24576, 40-bit universe)
    {
        enum ulong N2 = 24576;
        ulong* seq = cast(ulong*)glorp_malloc(N2 * ulong.sizeof);
        ulong* dec = cast(ulong*)glorp_malloc(N2 * ulong.sizeof);
        ulong cur = 0UL;
        for (ulong i = 0; i < N2; i++) {
            ulong r = splitmix64(&rng);
            seq[i] = cur;
            cur += 512UL + (r & 16383UL);
        }
        ulong univ2 = cur + 4096UL;
        checksum = test_dataset(seq, N2, univ2, dec, &rng, checksum);
    }

    // Dataset 3: Dense CSR graph row offsets with zero-degree duplicate rows (n = 16384)
    {
        enum ulong N3 = 16384;
        ulong* seq = cast(ulong*)glorp_malloc(N3 * ulong.sizeof);
        ulong* dec = cast(ulong*)glorp_malloc(N3 * ulong.sizeof);
        ulong cur = 0UL;
        for (ulong i = 0; i < N3; i++) {
            seq[i] = cur;
            ulong r = splitmix64(&rng);
            if ((r & 3UL) != 0UL) { // 25% duplicate offsets
                cur += 1UL + (r & 15UL);
            }
        }
        ulong univ3 = cur + 16UL;
        checksum = test_dataset(seq, N3, univ3, dec, &rng, checksum);
    }

    // Dataset 4: High-dynamic-range 64-bit telemetry delta offsets (44-bit universe, n = 8192)
    {
        enum ulong N4 = 8192;
        ulong* seq = cast(ulong*)glorp_malloc(N4 * ulong.sizeof);
        ulong* dec = cast(ulong*)glorp_malloc(N4 * ulong.sizeof);
        ulong cur = 1_000_000_000UL;
        for (ulong i = 0; i < N4; i++) {
            ulong r = splitmix64(&rng);
            cur += (r & 0x3FFFFFFFUL) + 1UL;
            seq[i] = cur;
        }
        ulong univ4 = cur + (1UL << 20);
        checksum = test_dataset(seq, N4, univ4, dec, &rng, checksum);
    }

    // Negative Wasm 3.0 exception tests (try_table / throw)
    {
        enum ulong NE = 64;
        ulong* bad = cast(ulong*)glorp_malloc(NE * ulong.sizeof);
        for (ulong i = 0; i < NE; i++) bad[i] = i * 100UL;

        // 1) Non-monotone sequence must throw $err_non_monotone and be caught cleanly
        bad[37] = bad[36] - 1UL;
        EliasFano ef_bad;
        ulong exn_code1 = 0;
        if (ef_build(&ef_bad, bad, NE, 10000UL, &exn_code1)) {
            return checksum ^ 0xDEAD0008UL;
        }
        checksum = fnv_mix(checksum, exn_code1);

        // 2) Out-of-universe element must throw $err_out_of_universe
        bad[37] = 3700UL;
        bad[63] = 10000UL; // >= universe
        ulong exn_code2 = 0;
        if (ef_build(&ef_bad, bad, NE, 10000UL, &exn_code2)) {
            return checksum ^ 0xDEAD0009UL;
        }
        checksum = fnv_mix(checksum, exn_code2);

        // 3) Out-of-bounds access index must throw $err_oob_query
        ulong exn_code3 = ef_checked_access_exn(NE + 5UL, NE);
        checksum = fnv_mix(checksum, exn_code3);
    }

    return checksum;
}
