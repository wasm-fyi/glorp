const std = @import("std");
const dss = @import("divsufsort64.zig");
const corpus = @import("corpus.zig");

const BLOCK_0: usize = 32768;
const BLOCK_1: usize = 49152;
const BLOCK_2: usize = 65536;

// ~4 MiB memory64 workspace (plenty for 64K blocks * 2 * 8-byte SA + buckets)
var arena_mem: [4 * 1024 * 1024]u8 align(16) = undefined;

fn countBwtRuns(bwt: []const u8) u64 {
    if (bwt.len == 0) return 0;
    var runs: u64 = 1;
    for (1..bwt.len) |i| {
        if (bwt[i] != bwt[i - 1]) runs += 1;
    }
    return runs;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    var hasher = std.hash.XxHash64.init(0xD175_0F50_6464);
    const sizes = [_]usize{ BLOCK_0, BLOCK_1, BLOCK_2 };

    for (sizes, 0..) |sz, kind| {
        fba.reset();
        const input = alloc.alloc(u8, sz) catch return 0xDEAD3001;
        const bwt = alloc.alloc(u8, sz) catch return 0xDEAD3002;
        const recon = alloc.alloc(u8, sz) catch return 0xDEAD3003;

        corpus.fillCorpusBlock(kind, input, 0xB076_4000_0001 + @as(u64, kind));

        const pid = dss.divbwt(alloc, input, bwt) catch return 0xDEAD3004;
        dss.inverseBwt(alloc, bwt, pid, recon) catch return 0xDEAD3005;

        if (!std.mem.eql(u8, input, recon)) {
            return 0xDEAD3006 + @as(u64, kind);
        }

        const runs = countBwtRuns(bwt);
        hasher.update(bwt);
        hasher.update(std.mem.asBytes(&pid));
        hasher.update(std.mem.asBytes(&runs));
    }

    return hasher.final();
}
