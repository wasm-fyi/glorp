// Double-hashed Bloom filter deduplication pipeline accumulating surviving event payloads.

inline fn h1(x: u32) u32 {
    var v = x *% 0x9E37_79B1;
    v ^= v >> 15;
    return v *% 0x85EB_CA6B;
}

inline fn h2(x: u32) u32 {
    var v = x *% 0xC2B2_AE35;
    v ^= v >> 13;
    return v *% 0x27D4_EB2F;
}

export fn benchmark() u32 {
    const words: usize = 64; // 2048-bit Bloom filter
    const n_bits: u32 = words * 32;
    const mask: u32 = n_bits - 1;
    const n_events: usize = 768;

    var bits: [words]u32 = @splat(0);
    var bits_snap: [words]u32 = undefined;

    var rng: u32 = 0x6D2B_79F5;
    var survivors: u32 = 0;
    var payload_acc: u32 = 0;

    for (0..n_events) |i| {
        rng = rng *% 1664525 +% 1013904223;
        // Key space of 500 produces natural duplicates over 768 events
        const key: u32 = (rng >> 16) % 500;
        const payload: u32 = (rng & 0xFFFF) +% 1;

        const a = h1(key);
        const b = h2(key) | 1;
        var seen = true;
        for (0..3) |k| {
            const bit_idx = (a +% @as(u32, @intCast(k)) *% b) & mask;
            const w = bit_idx >> 5;
            const bit = @as(u32, 1) << @as(u5, @truncate(bit_idx & 31));
            if ((bits[w] & bit) == 0) {
                seen = false;
                bits[w] |= bit;
            }
        }

        if (!seen) {
            survivors +%= 1;
            payload_acc +%= payload;
        }
        if (i == n_events / 2) {
            @memcpy(&bits_snap, &bits);
        }
    }

    var digest: u32 = (survivors << 16) ^ payload_acc;
    for (0..words) |w| {
        digest ^= bits[w] +% bits_snap[w];
        digest *%= 0x0100_0193;
    }
    return digest;
}
