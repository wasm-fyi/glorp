const std = @import("std");
const pq = @import("parquet_page.zig");
const corpus = @import("corpus.zig");

var g_arena_buf: [2 * 1024 * 1024]u8 = undefined;

fn runAllPages(allocator: std.mem.Allocator) !u64 {
    const configs = [_]struct { n: usize, card: usize, bw: u6 }{
        .{ .n = 2048, .card = 8, .bw = 3 },
        .{ .n = 2048, .card = 32, .bw = 5 },
        .{ .n = 2048, .card = 128, .bw = 7 },
        .{ .n = 2048, .card = 512, .bw = 9 },
        .{ .n = 2048, .card = 1024, .bw = 10 },
        .{ .n = 2048, .card = 2048, .bw = 11 },
    };

    var hasher = std.hash.Wyhash.init(0x517cc1b727220a95);
    var scratch: [32]u8 = undefined;

    for (configs, 0..) |cfg, idx| {
        const gen = try corpus.generateAndEncodePage(
            allocator,
            0x9e3779b97f4a7c15 +% @as(u64, idx) *% 1000003,
            cfg.n,
            cfg.card,
            cfg.bw,
        );
        const dec = try pq.decodeDataPage(allocator, &gen.dict, &gen.page);

        // Strict round-trip verification of rep levels, def levels, and materialized dictionary values
        for (0..cfg.n) |i| {
            if (dec.rep[i] != gen.exp.rep[i]) return 0xDEAD0001;
            if (dec.def[i] != gen.exp.def[i]) return 0xDEAD0002;
            if (dec.values[i] != gen.exp.values[i]) return 0xDEAD0003;
        }

        std.mem.writeInt(u64, scratch[0..8], @intCast(dec.num_rows), .little);
        std.mem.writeInt(u64, scratch[8..16], @intCast(dec.num_defined), .little);
        std.mem.writeInt(i64, scratch[16..24], dec.simd_sum, .little);
        std.mem.writeInt(u32, scratch[24..28], dec.simd_hash, .little);
        std.mem.writeInt(u32, scratch[28..32], @intCast(gen.page.dict_stream.len), .little);
        hasher.update(&scratch);
    }

    return hasher.final();
}

export fn benchmark() callconv(.c) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runAllPages(fba.allocator()) catch 0xDEADFFFF;
}
