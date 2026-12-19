module main;

import delta_codec;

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

void generateTimestamps(long* dst, size_t n, int regime, ulong seed) {
    ulong rng = seed;
    long ts = 1_734_500_000_000_000_000L; // ~2024 epoch in nanoseconds
    long step = 1_000_000L;               // 1ms base interval

    for (size_t i = 0; i < n; i++) {
        dst[i] = ts;
        ulong r = splitmix64(&rng);
        if (regime == 0) {
            // Regular 1ms heartbeat with +/- 32ns clock jitter
            long jitter = cast(long)(r & 63UL) - 32L;
            ts += step + jitter;
        } else if (regime == 1) {
            // Drifting sampling frequency + occasional burst gap
            if ((i & 127) == 0) {
                step = 500_000L + cast(long)((r >> 8) % 2_000_000UL);
            }
            long jitter = cast(long)((r >> 20) & 255UL) - 128L;
            ts += step + jitter;
        } else {
            // Multi-scale irregular event stream
            long delta = cast(long)(10_000UL + (r & 0x3FFFFUL));
            ts += delta;
        }
    }
}

extern(C) ulong benchmark() {
    glorp_heap_reset();

    enum size_t N = 16384;
    long* ts = cast(long*)glorp_malloc(N * long.sizeof);
    long* recon = cast(long*)glorp_malloc(N * long.sizeof);
    ubyte* comp = cast(ubyte*)glorp_malloc(N * 10);
    if (ts is null || recon is null || comp is null) return 0xDEAD7000UL;

    ulong acc = 14695981039346656037UL;

    for (int regime = 0; regime < 3; regime++) {
        generateTimestamps(ts, N, regime, 0xD317A6400001UL + cast(ulong)regime);

        EncodeResult enc = encodeDeltaDeltaZigZag(ts, N, comp);
        if (enc.compressed_bytes == 0 || enc.compressed_bytes >= N * 8) {
            return 0xDEAD7001UL + cast(ulong)regime;
        }

        if (!decodeDeltaDeltaZigZag(comp, enc.compressed_bytes, N, recon)) {
            return 0xDEAD7004UL + cast(ulong)regime;
        }

        for (size_t i = 0; i < N; i++) {
            if (ts[i] != recon[i]) return 0xDEAD7008UL + cast(ulong)regime;
        }

        ulong h_comp = XXH64(comp, enc.compressed_bytes, 0xD3176401UL + cast(ulong)regime);
        ulong h_rec = XXH64(recon, N * long.sizeof, 0xD317DEC1UL + cast(ulong)regime);
        acc = fnvMix(acc, h_comp);
        acc = fnvMix(acc, h_rec);
        acc = fnvMix(acc, enc.compressed_bytes);
        acc = fnvMix(acc, enc.small_dod_score);
    }

    glorp_free(comp);
    glorp_free(recon);
    glorp_free(ts);

    return acc;
}
