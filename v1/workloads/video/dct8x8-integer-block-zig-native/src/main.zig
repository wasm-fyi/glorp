// Separable 8x8 integer DCT-II and quantization over synthetic luma macroblocks.

const COS_ROW = [64]i32{
    181, 181, 181, 181, 181, 181, 181, 181,
    251, 213, 142,  50, -50,-142,-213,-251,
    236,  98, -98,-236,-236, -98,  98, 236,
    213, -50,-251,-142, 142, 251,  50,-213,
    181,-181,-181, 181, 181,-181,-181, 181,
    142,-251,  50, 213,-213, -50, 251,-142,
     98,-236, 236, -98, -98, 236,-236,  98,
     50,-142, 213,-251, 251,-213, 142, -50,
};

fn dct1d(src: *const [8]i32, dst: *[8]i32) void {
    for (0..8) |u| {
        var sum: i32 = 0;
        const base = u * 8;
        for (0..8) |x| {
            sum +%= src[x] *% COS_ROW[base + x];
        }
        dst[u] = @divTrunc(sum, 256);
    }
}

export fn benchmark() u32 {
    var raw: [64]i32 = undefined;
    var block: [64]i32 = undefined;
    var tmp: [64]i32 = undefined;
    var out: [64]i32 = undefined;

    var seed: u32 = 0xDC78_8000;
    var hash: u32 = 0x811C_9DC5;

    for (0..48) |_| {
        for (0..64) |i| {
            seed = seed *% 1664525 +% 1013904223;
            raw[i] = @as(i32, @intCast((seed >> 20) & 255)) -% 128;
        }
        @memcpy(block[0..64], raw[0..64]);

        // Row-wise 1D DCT
        for (0..8) |r| {
            var row_in: [8]i32 = undefined;
            var row_out: [8]i32 = undefined;
            for (0..8) |c| row_in[c] = block[r * 8 + c];
            dct1d(&row_in, &row_out);
            for (0..8) |c| tmp[r * 8 + c] = row_out[c];
        }

        // Column-wise 1D DCT + quantization
        for (0..8) |c| {
            var col_in: [8]i32 = undefined;
            var col_out: [8]i32 = undefined;
            for (0..8) |r| col_in[r] = tmp[r * 8 + c];
            dct1d(&col_in, &col_out);
            for (0..8) |r| {
                const q: i32 = @intCast(8 + (r + c) * 3);
                out[r * 8 + c] = @divTrunc(col_out[r], q);
            }
        }

        for (0..64) |i| {
            hash = (hash *% 31) ^ @as(u32, @bitCast(out[i]));
        }
    }
    return hash;
}
