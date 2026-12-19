module main;

import chameleon;

extern(C) {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void glorp_free(void* ptr);
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

pragma(inline, true)
ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

pragma(inline, true)
ulong fnvMix(ulong h, ulong v) {
    return (h ^ v) * 0x100000001b3UL;
}

void generateBlock(ubyte* dst, size_t len, int kind, ulong seed) {
    ulong rng = seed;
    if (kind == 0) {
        // 32-bit aligned database / columnar record page with repeated dictionary words
        static immutable uint[16] kDict = [
            0x20000001u, 0x20000002u, 0x41424344u, 0x00000000u,
            0xFFFFFFFFu, 0xDEADBEEFu, 0x00010002u, 0x676C6F72u,
            0x705F7633u, 0x00000400u, 0x00000800u, 0x12345678u,
            0x80000000u, 0x00000001u, 0xCAFEBABEu, 0x3F800000u
        ];
        size_t pos = 0;
        while (pos + 4 <= len) {
            ulong r = splitmix64(&rng);
            uint w = ((r & 7UL) != 0) ? kDict[(r >> 4) & 15UL] : cast(uint)(r >> 32);
            dst[pos + 0] = cast(ubyte)(w & 0xFFu);
            dst[pos + 1] = cast(ubyte)((w >> 8) & 0xFFu);
            dst[pos + 2] = cast(ubyte)((w >> 16) & 0xFFu);
            dst[pos + 3] = cast(ubyte)((w >> 24) & 0xFFu);
            pos += 4;
        }
        while (pos < len) {
            dst[pos++] = cast(ubyte)(splitmix64(&rng) & 0xFFu);
        }
    } else {
        // Structured JSON/HTTP telemetry lines (4-byte word repeats + ASCII variation)
        static immutable string[4] kFrags = [
            "{\"host\":\"node-04\",",
            "\"status\":200,\"lat\":",
            "12,\"path\":\"/v3/chameleon\",",
            "\"ok\":true}\n"
        ];
        size_t pos = 0;
        int fi = 0;
        while (pos < len) {
            string f = kFrags[fi & 3];
            for (size_t k = 0; k < f.length && pos < len; k++) {
                dst[pos++] = cast(ubyte)f[k];
            }
            if ((fi & 7) == 7 && pos < len) {
                dst[pos++] = cast(ubyte)('0' + (splitmix64(&rng) % 10UL));
            }
            fi++;
        }
    }
}

extern(C) ulong benchmark() {
    glorp_heap_reset();

    enum size_t MAX_RAW = 65536;
    ubyte* raw = cast(ubyte*)glorp_malloc(MAX_RAW);
    ubyte* comp = cast(ubyte*)glorp_malloc(MAX_RAW + 8192);
    ubyte* recon = cast(ubyte*)glorp_malloc(MAX_RAW);
    if (raw is null || comp is null || recon is null) return 0xDEAD8000UL;

    static immutable size_t[3] kSizes = [32771, 49155, 65536];
    ulong acc = 14695981039346656037UL;

    for (int i = 0; i < 3; i++) {
        size_t len = kSizes[i];
        generateBlock(raw, len, i & 1, 0xC4A3E1040001UL + cast(ulong)i);

        ChameleonStats st = chameleonCompress(raw, len, comp);
        if (st.out_bytes == 0 || st.out_bytes >= len) {
            return 0xDEAD8001UL + cast(ulong)i;
        }

        size_t rec_len = 0;
        if (!chameleonDecompress(comp, st.out_bytes, recon, MAX_RAW, &rec_len)) {
            return 0xDEAD8004UL + cast(ulong)i;
        }
        if (rec_len != len) return 0xDEAD8008UL + cast(ulong)i;

        for (size_t k = 0; k < len; k++) {
            if (raw[k] != recon[k]) return 0xDEAD8010UL + cast(ulong)i;
        }

        ulong h_comp = XXH64(comp, st.out_bytes, 0xC4A36401UL + cast(ulong)i);
        ulong h_rec = XXH64(recon, len, 0xC4A3DEC1UL + cast(ulong)i);
        acc = fnvMix(acc, h_comp);
        acc = fnvMix(acc, h_rec);
        acc = fnvMix(acc, st.out_bytes);
        acc = fnvMix(acc, st.dict_hits);
        acc = fnvMix(acc, st.dict_misses);
    }

    glorp_free(recon);
    glorp_free(comp);
    glorp_free(raw);

    return acc;
}
