// Move-to-front (MTF) coding followed by bijective zero-run-length (RLE0) encoding on skewed byte streams.

export fn benchmark() u32 {
    const n: usize = 512;
    const alpha: usize = 64;
    var input: [n]u8 = undefined;
    var mtf_out: [n]u8 = undefined;
    var mtf_copy: [n]u8 = undefined;
    var rle_out: [n * 2]u8 = undefined;
    var list: [alpha]u8 = undefined;

    for (0..alpha) |i| list[i] = @intCast(i);

    // Skewed byte stream with frequent local symbol runs (BWT-like output)
    var rng: u32 = 0x1337_BEEF;
    var cur: u8 = 0;
    for (0..n) |i| {
        rng = rng *% 1664525 +% 1013904223;
        const r = (rng >> 24) & 15;
        if (r < 9) {
            input[i] = cur;
        } else if (r < 13) {
            cur = @truncate((cur + 1) & 63);
            input[i] = cur;
        } else {
            cur = @truncate((rng >> 16) & 63);
            input[i] = cur;
        }
    }

    // Move-to-front transform
    for (0..n) |i| {
        const sym = input[i];
        var pos: usize = 0;
        while (pos < alpha and list[pos] != sym) : (pos += 1) {}
        mtf_out[i] = @intCast(pos);
        var j: usize = pos;
        while (j > 0) : (j -= 1) {
            list[j] = list[j - 1];
        }
        list[0] = sym;
    }

    @memcpy(&mtf_copy, &mtf_out);

    // Bijective zero-run-length encoding (RUNA=0, RUNB=1, non-zero symbols shifted +1)
    var out_len: usize = 0;
    var zero_run: u32 = 0;
    for (0..n) |i| {
        const v = mtf_copy[i];
        if (v == 0) {
            zero_run += 1;
        } else {
            while (zero_run > 0) {
                rle_out[out_len] = @truncate((zero_run - 1) & 1);
                out_len += 1;
                zero_run = (zero_run - 1) >> 1;
            }
            rle_out[out_len] = v + 1;
            out_len += 1;
        }
    }
    while (zero_run > 0) {
        rle_out[out_len] = @truncate((zero_run - 1) & 1);
        out_len += 1;
        zero_run = (zero_run - 1) >> 1;
    }

    var hash: u32 = @as(u32, @intCast(out_len)) *% 0x9E37_79B9;
    for (0..out_len) |i| {
        hash ^= @as(u32, rle_out[i]);
        hash *%= 0x0100_0193;
    }
    return hash;
}
