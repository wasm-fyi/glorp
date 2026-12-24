// Sliding-window canonical k-mer minimizer sketches over synthetic DNA sequences.

fn hashKmer(x_in: u32) u32 {
    var x = x_in;
    x = ((x >> 16) ^ x) *% 0x45D9_F3B;
    x = ((x >> 16) ^ x) *% 0x45D9_F3B;
    x = (x >> 16) ^ x;
    return x;
}

export fn benchmark() u32 {
    const seq_len: usize = 512;
    const k: usize = 11;
    const window: usize = 16;
    const k_mask: u32 = (@as(u32, 1) << (2 * k)) - 1;
    const rc_shift: u5 = @intCast(2 * (k - 1));

    var seq: [seq_len]u8 = undefined;
    var seq_copy: [seq_len]u8 = undefined;

    var rng: u32 = 0xA1B2_C3D4;
    for (0..seq_len) |i| {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        seq[i] = @truncate(rng & 3);
    }

    @memcpy(&seq_copy, &seq);

    var kmer_hashes: [seq_len]u32 = @splat(0);
    var fwd: u32 = 0;
    var rev: u32 = 0;
    var count: usize = 0;

    for (0..seq_len) |i| {
        const base: u32 = seq_copy[i];
        const comp: u32 = base ^ 3;
        fwd = ((fwd << 2) | base) & k_mask;
        rev = (rev >> 2) | (comp << rc_shift);
        if (i + 1 >= k) {
            const canon = if (fwd < rev) fwd else rev;
            kmer_hashes[count] = hashKmer(canon);
            count += 1;
        }
    }

    // Sliding window minimizer sketch
    var sketch_hash: u32 = 0x811C_9DC5;
    var last_pos: usize = seq_len;
    var unique_minimizers: u32 = 0;

    var w: usize = 0;
    while (w + window <= count) : (w += 1) {
        var min_val: u32 = 0xFFFF_FFFF;
        var min_pos: usize = w;
        for (w .. w + window) |j| {
            if (kmer_hashes[j] < min_val) {
                min_val = kmer_hashes[j];
                min_pos = j;
            }
        }
        if (min_pos != last_pos) {
            last_pos = min_pos;
            unique_minimizers +%= 1;
            sketch_hash ^= min_val +% @as(u32, @intCast(min_pos));
            sketch_hash *%= 0x0100_0193;
        }
    }

    return sketch_hash ^ (unique_minimizers << 16);
}
