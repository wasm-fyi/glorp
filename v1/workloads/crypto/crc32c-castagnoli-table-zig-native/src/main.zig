// Castagnoli CRC-32C checksums across multi-chunk payloads using a generated 256-entry lookup table.

export fn benchmark() u32 {
    // Generate 256-entry reflected Castagnoli (0x82F63B78) lookup table
    var table: [256]u32 = undefined;
    for (0..256) |i| {
        var c: u32 = @intCast(i);
        for (0..8) |_| {
            if ((c & 1) != 0) {
                c = (c >> 1) ^ 0x82F6_3B78;
            } else {
                c >>= 1;
            }
        }
        table[i] = c;
    }

    const chunk_len: usize = 512;
    var chunk_a: [chunk_len]u8 = undefined;
    var chunk_b: [chunk_len]u8 = undefined;

    var rng: u32 = 0x3C6E_F372;
    for (0..chunk_len) |i| {
        rng = rng *% 1664525 +% 1013904223;
        chunk_a[i] = @truncate(rng >> 24);
    }

    var total_crc: u32 = 0xFFFF_FFFF;
    for (0..8) |round| {
        @memcpy(&chunk_b, &chunk_a);
        // Perturb a few bytes per chunk to simulate multi-chunk payloads
        const off = (round * 53) & (chunk_len - 1);
        chunk_b[off] ^= @truncate(total_crc);
        chunk_b[(off + 17) & (chunk_len - 1)] +%= @truncate(round * 19 + 7);

        var crc: u32 = total_crc;
        for (0..chunk_len) |i| {
            const idx: usize = (crc ^ chunk_b[i]) & 0xFF;
            crc = (crc >> 8) ^ table[idx];
        }
        total_crc = crc;
        chunk_a[round * 31] = @truncate(crc >> 16);
    }

    return ~total_crc;
}
