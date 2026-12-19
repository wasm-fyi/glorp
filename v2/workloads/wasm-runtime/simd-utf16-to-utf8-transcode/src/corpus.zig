const std = @import("std");

pub const CorpusKind = enum(u8) {
    pure_ascii_json = 0,
    latin_greek_cyrillic_bmp2 = 1,
    cjk_bmp3 = 2,
    emoji_smp_surrogates = 3,
    mixed_document = 4,
};

fn writeU16Le(buf: *std.ArrayListUnmanaged(u8), alloc: std.mem.Allocator, val: u16) !void {
    var b: [2]u8 = undefined;
    std.mem.writeInt(u16, &b, val, .little);
    try buf.appendSlice(alloc, &b);
}

fn appendCodepointUtf16Le(buf: *std.ArrayListUnmanaged(u8), alloc: std.mem.Allocator, cp: u21) !void {
    if (cp <= 0xFFFF) {
        try writeU16Le(buf, alloc, @intCast(cp));
    } else {
        const sub = cp - 0x10000;
        const hi: u16 = @intCast(0xD800 + (sub >> 10));
        const lo: u16 = @intCast(0xDC00 + (sub & 0x3FF));
        try writeU16Le(buf, alloc, hi);
        try writeU16Le(buf, alloc, lo);
    }
}

pub fn buildCorpus(alloc: std.mem.Allocator, kind: CorpusKind, seed: u64, unit_count: usize) ![]u8 {
    var list: std.ArrayListUnmanaged(u8) = .empty;
    try list.ensureTotalCapacity(alloc, unit_count * 2);

    var prng = std.Random.DefaultPrng.init(seed);
    const rng = prng.random();

    switch (kind) {
        .pure_ascii_json => {
            const template = "{\"id\":42,\"user\":\"wasm_simd\",\"status\":\"ok\",\"score\":987654,\"tags\":[\"utf16\",\"utf8\",\"simd128\"]}\n";
            var i: usize = 0;
            while (i < unit_count) : (i += 1) {
                const ch = template[i % template.len];
                try writeU16Le(&list, alloc, ch);
            }
        },
        .latin_greek_cyrillic_bmp2 => {
            // Codepoints strictly in [0x0080, 0x07FF] to stress 2-byte SIMD BMP runs
            var i: usize = 0;
            while (i < unit_count) : (i += 1) {
                const band = rng.intRangeAtMost(u8, 0, 2);
                const cp: u16 = switch (band) {
                    0 => 0x00C0 + rng.intRangeAtMost(u16, 0, 0x003F),
                    1 => 0x0391 + rng.intRangeAtMost(u16, 0, 0x0038),
                    else => 0x0410 + rng.intRangeAtMost(u16, 0, 0x003F),
                };
                try writeU16Le(&list, alloc, cp);
            }
        },
        .cjk_bmp3 => {
            var i: usize = 0;
            while (i < unit_count) : (i += 1) {
                const cp: u16 = 0x4E00 + rng.intRangeAtMost(u16, 0, 0x4EFF);
                try writeU16Le(&list, alloc, cp);
            }
        },
        .emoji_smp_surrogates => {
            var i: usize = 0;
            while (i + 1 < unit_count) : (i += 2) {
                const cp: u21 = 0x1F300 + @as(u21, rng.intRangeAtMost(u16, 0, 0x06FF));
                try appendCodepointUtf16Le(&list, alloc, cp);
            }
        },
        .mixed_document => {
            var i: usize = 0;
            while (i < unit_count) {
                const r = rng.intRangeAtMost(u8, 0, 99);
                if (r < 55 and i + 24 <= unit_count) {
                    // Contiguous ASCII run of 24 chars to trigger 16-byte ASCII SIMD path
                    var k: usize = 0;
                    while (k < 24) : (k += 1) {
                        const c: u16 = 'a' + @as(u16, @intCast((i + k) % 26));
                        try writeU16Le(&list, alloc, c);
                    }
                    i += 24;
                } else if (r < 75 and i + 10 <= unit_count) {
                    var k: usize = 0;
                    while (k < 10) : (k += 1) {
                        const cp: u16 = 0x03B1 + @as(u16, @intCast(k));
                        try writeU16Le(&list, alloc, cp);
                    }
                    i += 10;
                } else if (r < 90) {
                    const cp: u16 = 0x3042 + rng.intRangeAtMost(u16, 0, 0x0050);
                    try writeU16Le(&list, alloc, cp);
                    i += 1;
                } else if (i + 2 <= unit_count) {
                    const cp: u21 = 0x1F600 + @as(u21, rng.intRangeAtMost(u16, 0, 0x004F));
                    try appendCodepointUtf16Le(&list, alloc, cp);
                    i += 2;
                } else {
                    try writeU16Le(&list, alloc, 'Z');
                    i += 1;
                }
            }
        },
    }

    return list.toOwnedSlice(alloc);
}
