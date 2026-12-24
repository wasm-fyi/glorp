// Backward bitset liveness dataflow fixed-point iteration over synthetic basic-block CFGs.

export fn benchmark() u32 {
    const num_blocks: usize = 64;
    var use_set: [num_blocks]u32 = undefined;
    var def_set: [num_blocks]u32 = undefined;
    var succ0: [num_blocks]usize = undefined;
    var succ1: [num_blocks]usize = undefined;

    var live_in: [num_blocks]u32 = @splat(0);
    var live_out: [num_blocks]u32 = @splat(0);
    var prev_in: [num_blocks]u32 = @splat(0);

    var rng: u32 = 0xBEEF_1337;
    for (0..num_blocks) |b| {
        rng = rng *% 1664525 +% 1013904223;
        use_set[b] = (rng >> 8) & 0x0F0F_0F0F;
        rng = rng *% 1664525 +% 1013904223;
        def_set[b] = (rng >> 12) & 0x0333_3333;

        if (b + 1 < num_blocks) {
            succ0[b] = b + 1;
            // Mix forward branches and loop back-edges
            succ1[b] = if ((b & 7) == 5) b - 4 else if (b + 3 < num_blocks) b + 3 else num_blocks - 1;
        } else {
            succ0[b] = num_blocks;
            succ1[b] = num_blocks;
        }
    }

    var iters: u32 = 0;
    while (iters < 32) : (iters += 1) {
        @memcpy(&prev_in, &live_in);
        var changed = false;

        var b: usize = num_blocks;
        while (b > 0) {
            b -= 1;
            var out_bits: u32 = 0;
            if (succ0[b] < num_blocks) out_bits |= live_in[succ0[b]];
            if (succ1[b] < num_blocks) out_bits |= live_in[succ1[b]];
            const in_bits = use_set[b] | (out_bits & ~def_set[b]);

            live_out[b] = out_bits;
            live_in[b] = in_bits;
            if (in_bits != prev_in[b]) changed = true;
        }
        if (!changed) break;
    }

    var hash: u32 = iters *% 0x9E37_79B9;
    for (0..num_blocks) |b| {
        hash ^= live_in[b] +% (live_out[b] << 1);
        hash *%= 0x0100_0193;
    }
    return hash;
}
