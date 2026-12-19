module main;
import fst;

const uint NUM_ENTRIES = 2560; // 10 namespaces * 16 groups * 16 items

struct Entry {
    char[40] key;
    uint len;
    ulong val;
}

Entry[NUM_ENTRIES] g_entries;

fn void format_sorted_corpus() {
    // Generate lexicographically sorted keys sharing rich prefixes AND suffixes:
    //   "ns/<00..09>/bucket/<00..15>/item_<00..15>.wasm"
    //Wait: since '0'..'9' and 'a'..'z' are ordered, formatting 2-digit decimal indices keeps exact sorted order!
    char[10]* ns_names = null;
    (void)ns_names;
    char[4][10] ns_tags = {
        "api0", "api1", "bin0", "bin1", "cdn0",
        "cdn1", "idx0", "idx1", "sys0", "sys1",
    };
    char[5][4] suffixes = {
        ".json", ".meta", ".wasm", ".zlib",
    };

    uint idx = 0;
    for (uint ns = 0; ns < 10; ns++) {
        for (uint b = 0; b < 16; b++) {
            for (uint item = 0; item < 16; item++) {
                Entry* e = &g_entries[idx];
                uint p = 0;
                // "ns/"
                e.key[p++] = 'n'; e.key[p++] = 's'; e.key[p++] = '/';
                for (uint k = 0; k < 4; k++) e.key[p++] = ns_tags[ns][k];
                e.key[p++] = '/';
                // "b00/"
                e.key[p++] = 'b';
                e.key[p++] = (char)('0' + (b / 10));
                e.key[p++] = (char)('0' + (b % 10));
                e.key[p++] = '/';
                // "k00"
                e.key[p++] = 'k';
                e.key[p++] = (char)('0' + (item / 10));
                e.key[p++] = (char)('0' + (item % 10));
                // Shared suffix (chosen by item & 3 so suffixes share across all buckets/namespaces)
                uint sf = item & 3;
                for (uint k = 0; k < 5; k++) e.key[p++] = suffixes[sf][k];
                e.len = p;

                // Deterministic non-trivial value (testing output monoid pushing)
                e.val = ((ulong)(ns + 1) * 10007) + ((ulong)b * 313) + ((ulong)item * 17) + (ulong)(sf == 2 ? 500000 : 100);
                idx++;
            }
        }
    }
}

fn ulong benchmark() @export("benchmark") {
    fst::fst_init();
    format_sorted_corpus();

    for (uint i = 0; i < NUM_ENTRIES; i++) {
        fst::fst_add(&g_entries[i].key[0], g_entries[i].len, g_entries[i].val);
    }
    fst::fst_finish();

    ulong hash = 14695981039346656037;

    // 1. Exact lookup verification for every single inserted key
    for (uint i = 0; i < NUM_ENTRIES; i++) {
        ulong got = 0;
        if (!fst::fst_get(&g_entries[i].key[0], g_entries[i].len, &got)) {
            return 0xDEAD0001;
        }
        if (got != g_entries[i].val) {
            return 0xDEAD0002;
        }
        hash = fst::fnv_mix(hash, got);
    }

    // 2. Negative probe verification (mutated keys + prefix-only probes)
    for (uint i = 0; i < 256; i++) {
        char[40] probe;
        uint plen = g_entries[i * 10].len;
        for (uint k = 0; k < plen; k++) probe[k] = g_entries[i * 10].key[k];
        probe[plen - 1] = 'x'; // invalidate suffix
        ulong dummy = 0;
        if (fst::fst_get(&probe[0], plen, &dummy)) return 0xDEAD0003;
        // Prefix-only probe (not a final key)
        if (fst::fst_get(&probe[0], 8, &dummy)) return 0xDEAD0004;
    }

    // 3. Prefix-range aggregate queries across namespaces and buckets
    for (uint ns = 0; ns < 10; ns++) {
        char[16] pref;
        uint idx = ns * 256;
        for (uint k = 0; k < 8; k++) pref[k] = g_entries[idx].key[k]; // "ns/api0/"
        uint cnt = 0;
        ulong sum = 0;
        fst::fst_prefix_aggregate(&pref[0], 8, &cnt, &sum);
        if (cnt != 256) return 0xDEAD0005;

        ulong exp_sum = 0;
        for (uint j = 0; j < 256; j++) exp_sum += g_entries[idx + j].val;
        if (sum != exp_sum) return 0xDEAD0006;

        hash = fst::fnv_mix(hash, sum);
    }

    // Verify suffix deduplication genuinely compressed the graph
    if (fst::g_fst.dedup_hits == 0) return 0xDEAD0007;

    hash = fst::fnv_mix(hash, (ulong)fst::g_fst.byte_pos);
    hash = fst::fnv_mix(hash, (ulong)fst::g_fst.dedup_hits);
    hash = fst::fnv_mix(hash, (ulong)fst::g_fst.meta_count);
    return hash;
}
