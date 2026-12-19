const std = @import("std");
const sc = @import("scoring.zig");
const hb = @import("hirschberg.zig");
const corpus = @import("corpus.zig");

var heap_buf: [2 * 1024 * 1024]u8 = undefined;

fn hashU32(hasher: *std.hash.XxHash64, v: u32) void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .little);
    hasher.update(&b);
}

fn hashI32(hasher: *std.hash.XxHash64, v: i32) void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(i32, &b, v, .little);
    hasher.update(&b);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var hasher = std.hash.XxHash64.init(0x4849525343484252);

    const models = [_]sc.ScoreModel{
        .{ .match = 2, .transition = -3, .transversion = -5, .gap = -4 },
        .{ .match = 5, .transition = -2, .transversion = -4, .gap = -6 },
    };

    // 1. Cross-check Hirschberg against full 2D Needleman-Wunsch on 256-bp contig slice
    {
        const pair = corpus.synthContigPair(alloc, 0xCAFEBABE01, 256) catch return 1;
        var res = hb.alignHirschberg(alloc, pair.a, pair.b, models[0]) catch return 2;
        const nw_score = sc.needlemanWunschScore(alloc, pair.a, pair.b, models[0]) catch return 3;
        if (!res.verify(pair.a, pair.b, models[0]) or res.score != nw_score) return 100;
        hashI32(&hasher, res.score);
        hashI32(&hasher, nw_score);
        hashU32(&hasher, 1);
        res.ops.deinit(alloc);
        alloc.free(pair.a);
        alloc.free(pair.b);
    }

    // 2. Align kilobase DNA contigs (1280..2048 bp) in O(min(n,m)) space
    const contig_lens = [_]usize{ 1280, 1536, 1792, 2048 };
    for (contig_lens, 0..) |clen, idx| {
        const model = models[idx % models.len];
        const pair = corpus.synthContigPair(alloc, 0x1020304050 +% @as(u64, idx) *% 7919, clen) catch return 4;
        var res = hb.alignHirschberg(alloc, pair.a, pair.b, model) catch return 5;
        const opt_score = hb.computeLinearScoreOnly(alloc, pair.a, pair.b, model) catch return 6;
        if (!res.verify(pair.a, pair.b, model) or res.score != opt_score) return 200 + @as(u64, idx);

        hashI32(&hasher, res.score);
        hashU32(&hasher, res.matches);
        hashU32(&hasher, res.mismatches);
        hashU32(&hasher, res.insertions);
        hashU32(&hasher, res.deletions);
        hashU32(&hasher, @intCast(res.ops.items.len));
        hashU32(&hasher, 1);
        for (res.ops.items) |op| {
            hashU32(&hasher, @as(u32, op.op) | (@as(u32, op.len) << 8));
        }

        res.ops.deinit(alloc);
        alloc.free(pair.a);
        alloc.free(pair.b);
    }

    return hasher.final();
}
