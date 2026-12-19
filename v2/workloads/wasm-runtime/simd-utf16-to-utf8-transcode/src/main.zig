const std = @import("std");
const transcoder = @import("transcoder.zig");
const corpus = @import("corpus.zig");

var arena_storage: [1024 * 1024]u8 = undefined;

fn checkMalformedCases() u64 {
    var acc: u64 = 0x9E3779B97F4A7C15;
    var out_buf: [64]u8 = undefined;

    // 1. Unpaired high surrogate at EOF
    const bad1 = [_]u8{ 0x00, 0xD8 };
    if (transcoder.transcodeUtf16LeToUtf8(&bad1, &out_buf)) |_| {
        return 0xDEAD0001;
    } else |err| {
        acc ^= @intFromError(err);
    }

    // 2. High surrogate followed by ASCII instead of low surrogate
    const bad2 = [_]u8{ 0x01, 0xD8, 0x41, 0x00 };
    if (transcoder.transcodeUtf16LeToUtf8(&bad2, &out_buf)) |_| {
        return 0xDEAD0002;
    } else |err| {
        acc = (acc *% 1099511628211) ^ @intFromError(err);
    }

    // 3. Unpaired low surrogate
    const bad3 = [_]u8{ 0x41, 0x00, 0x00, 0xDC };
    if (transcoder.transcodeUtf16LeToUtf8(&bad3, &out_buf)) |_| {
        return 0xDEAD0003;
    } else |err| {
        acc = (acc *% 1099511628211) ^ @intFromError(err);
    }

    // 4. Odd byte length
    const bad4 = [_]u8{ 0x41, 0x00, 0x42 };
    if (transcoder.transcodeUtf16LeToUtf8(&bad4, &out_buf)) |_| {
        return 0xDEAD0004;
    } else |err| {
        acc = (acc *% 1099511628211) ^ @intFromError(err);
    }

    return acc;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_storage);
    const alloc = fba.allocator();

    var hasher = std.hash.XxHash64.init(0x517CC1B727220A95);
    const mal = checkMalformedCases();
    if (mal >> 16 == 0xDEAD) return mal;
    hasher.update(std.mem.asBytes(&mal));

    const kinds = [_]corpus.CorpusKind{
        .pure_ascii_json,
        .latin_greek_cyrillic_bmp2,
        .cjk_bmp3,
        .emoji_smp_surrogates,
        .mixed_document,
    };

    const lengths = [_]usize{ 4096, 4097, 2048, 2050, 8195 };

    for (kinds, 0..) |kind, idx| {
        const src_bytes = corpus.buildCorpus(alloc, kind, 0xA5A50001 + idx, lengths[idx]) catch return 0xDEAD0010;
        const max_out = src_bytes.len * 2 + 16;
        const simd_out = alloc.alloc(u8, max_out) catch return 0xDEAD0011;
        const ref_out = alloc.alloc(u8, max_out) catch return 0xDEAD0012;

        // Run SIMD128 transcoder across multiple passes for substantial work
        var stats: transcoder.TranscodeStats = undefined;
        var rep: usize = 0;
        while (rep < 16) : (rep += 1) {
            stats = transcoder.transcodeUtf16LeToUtf8(src_bytes, simd_out) catch return 0xDEAD0013;
        }

        // Cross-check exact output against std.unicode.utf16LeToUtf8
        const src_u16 = alloc.alloc(u16, src_bytes.len / 2) catch return 0xDEAD0014;
        @memcpy(std.mem.sliceAsBytes(src_u16), src_bytes);
        const ref_len = std.unicode.utf16LeToUtf8(ref_out, src_u16) catch return 0xDEAD0014;
        if (ref_len != stats.bytes_written) return 0xDEAD0015;
        if (!std.mem.eql(u8, simd_out[0..stats.bytes_written], ref_out[0..ref_len])) return 0xDEAD0016;

        // Exercise bulk-memory copy into scratch staging buffer
        const copy_out = alloc.alloc(u8, stats.bytes_written) catch return 0xDEAD0017;
        @memcpy(copy_out, simd_out[0..stats.bytes_written]);

        hasher.update(copy_out);
        hasher.update(std.mem.asBytes(&stats.bytes_written));
        hasher.update(std.mem.asBytes(&stats.ascii16_blocks));
        hasher.update(std.mem.asBytes(&stats.bmp2_8_blocks));
        hasher.update(std.mem.asBytes(&stats.scalar_codepoints));
        hasher.update(std.mem.asBytes(&stats.surrogate_pairs));
    }

    return hasher.final();
}
