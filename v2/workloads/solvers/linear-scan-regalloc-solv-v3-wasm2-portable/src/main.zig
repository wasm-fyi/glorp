const std = @import("std");
const ir = @import("ir.zig");
const regalloc = @import("regalloc.zig");

var g_arena_buf: [2 * 1024 * 1024]u8 align(32) = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var hasher = std.crypto.hash.Blake3.init(.{});
    const reg_budgets = [_]usize{ 4, 8, 12, 16 };

    for (0..4) |scenario| {
        for (reg_budgets) |k| {
            fba.reset();
            const intervals = ir.buildSsaIntervals(alloc, scenario, k) catch return 0xBAD1;
            const stats = regalloc.runLinearScan(alloc, intervals, k) catch return 0xBAD2;

            const words: [7]u64 = .{
                @intCast(scenario),
                @intCast(k),
                @intCast(stats.allocated_count),
                @intCast(stats.split_count),
                @intCast(stats.spill_count),
                stats.total_spill_cost,
                stats.digest,
            };
            hasher.update(std.mem.sliceAsBytes(&words));
        }
    }

    var final_digest: [32]u8 = undefined;
    hasher.final(&final_digest);
    return std.mem.readInt(u64, final_digest[0..8], .little);
}
