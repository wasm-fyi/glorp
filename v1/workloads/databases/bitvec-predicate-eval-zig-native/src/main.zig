// Columnar conjunctive range predicate evaluation into packed 32-bit selection bitvectors.

export fn benchmark() u32 {
    const n_rows: usize = 512;
    const n_words: usize = n_rows / 32;

    var col_price: [n_rows]i32 = undefined;
    var col_qty: [n_rows]i32 = undefined;
    var col_region: [n_rows]u8 = undefined;

    var rng: u32 = 0x7711_2233;
    for (0..n_rows) |i| {
        rng = rng *% 1664525 +% 1013904223;
        col_price[i] = @intCast((rng >> 16) % 1000);
        rng = rng *% 1664525 +% 1013904223;
        col_qty[i] = @intCast((rng >> 20) % 100);
        col_region[i] = @truncate((rng >> 12) & 7);
    }

    var sel_a: [n_words]u32 = @splat(0);
    var sel_b: [n_words]u32 = @splat(0);
    var sel_out: [n_words]u32 = undefined;

    var digest: u32 = 0x811C_9DC5;

    // Evaluate 4 distinct conjunctive filter queries
    for (0..4) |q| {
        const min_p: i32 = @intCast(120 + q * 80);
        const max_p: i32 = min_p +% 420;
        const min_q: i32 = @intCast(15 + q * 10);
        const target_reg: u8 = @intCast(q + 2);

        for (0..n_words) |w| {
            var mask_a: u32 = 0;
            var mask_b: u32 = 0;
            const base = w * 32;
            for (0..32) |bit| {
                const r = base + bit;
                const b: u32 = @as(u32, 1) << @as(u5, @intCast(bit));
                if (col_price[r] >= min_p and col_price[r] <= max_p) mask_a |= b;
                if (col_qty[r] >= min_q and col_region[r] <= target_reg) mask_b |= b;
            }
            sel_a[w] = mask_a;
            sel_b[w] = mask_b;
        }

        @memcpy(&sel_out, &sel_a);

        var matches: u32 = 0;
        var sum_val: i32 = 0;
        for (0..n_words) |w| {
            const combined = sel_out[w] & sel_b[w];
            sel_out[w] = combined;
            matches +%= @popCount(combined);
            var bits = combined;
            while (bits != 0) {
                const tz: usize = @ctz(bits);
                sum_val +%= col_price[w * 32 + tz] *% col_qty[w * 32 + tz];
                bits &= bits - 1;
            }
        }

        digest ^= (matches << 20) ^ @as(u32, @bitCast(sum_val));
        digest *%= 0x0100_0193;
    }

    return digest;
}
