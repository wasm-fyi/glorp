module main;

import ehash_types;
import bucket;
import directory;

extern (C) ulong benchmark() nothrow @nogc {
    glorp_heap_reset();

    ExtendibleHash eh;
    ehashInit(eh, 4u, 0x20261218A5A5A5A5UL);

    ulong rng = 0xCAFEBABE12345678UL;
    ulong checksum = 0x9E3779B97F4A7C15UL;

    enum uint N = 55000u;
    for (uint i = 0; i < N; i++) {
        ulong k = splitmix64(rng) ^ (cast(ulong)i << 32);
        ulong v = (k * 0xBF58476D1CE4E5B9UL) ^ cast(ulong)i;
        ehashPut(eh, k, v);
    }

    /* Point lookups + value mutations */
    ulong rng2 = 0xCAFEBABE12345678UL;
    ulong hits = 0;
    ulong misses = 0;
    for (uint i = 0; i < N; i++) {
        ulong k = splitmix64(rng2) ^ (cast(ulong)i << 32);
        if ((i & 1u) == 0u) {
            ulong v = 0;
            if (ehashGet(&eh, k, v)) {
                hits++;
                checksum = fnv1a64(checksum, v);
                if ((i & 3u) == 0u) {
                    ehashPut(eh, k, v ^ 0x1122334455667788UL);
                }
            }
        } else if ((i & 7u) == 3u) {
            ulong v = 0;
            if (!ehashGet(&eh, k ^ 0xBAD0C0DE12345678UL, v)) {
                misses++;
            }
        }
    }

    /* Delete 38,000 keys to trigger bucket merges and directory halvings */
    ulong rng3 = 0xCAFEBABE12345678UL;
    ulong dels = 0;
    for (uint i = 0; i < N; i++) {
        ulong k = splitmix64(rng3) ^ (cast(ulong)i << 32);
        if (i < 38000u) {
            if (ehashDel(eh, k)) {
                dels++;
            }
        }
    }

    /* Re-insert 12,000 keys */
    for (uint i = 0; i < 12000u; i++) {
        ulong k = splitmix64(rng) ^ 0xABCD000011110000UL;
        ehashPut(eh, k, k ^ cast(ulong)i * 31UL);
    }

    checksum = fnv1a64(checksum, hits);
    checksum = fnv1a64(checksum, misses);
    checksum = fnv1a64(checksum, dels);
    checksum = fnv1a64(checksum, ehashAuditDigest(&eh));
    return checksum;
}
