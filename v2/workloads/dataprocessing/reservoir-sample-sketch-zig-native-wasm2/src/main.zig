// Deterministic Algorithm-R reservoir sampling over a synthetic stream with retained-item hashing.

export fn benchmark() u32 {
    const k: usize = 64;
    const stream_len: usize = 2048;

    var reservoir: [k]u32 = undefined;
    var snapshot: [k]u32 = undefined;

    var rng: u32 = 0x8F4C_2A1B;
    var item_gen: u32 = 0x1000_0001;

    // Fill initial reservoir
    for (0..k) |i| {
        item_gen = item_gen *% 2654435761 +% 17;
        reservoir[i] = item_gen;
    }

    // Stream remaining elements with Algorithm R replacement
    var mid_hash: u32 = 0;
    for (k..stream_len) |i| {
        item_gen = item_gen *% 2654435761 +% 17;
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        const j: usize = rng % (i + 1);
        if (j < k) {
            reservoir[j] = item_gen;
        }
        if (i == stream_len / 2) {
            @memcpy(&snapshot, &reservoir);
            for (0..k) |m| {
                mid_hash ^= snapshot[m];
                mid_hash *%= 0x0100_0193;
            }
        }
    }

    var digest: u32 = mid_hash ^ 0x811C_9DC5;
    for (0..k) |i| {
        digest ^= reservoir[i] +% snapshot[i];
        digest *%= 0x0100_0193;
    }
    return digest;
}
