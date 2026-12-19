const std = @import("std");
const wang = @import("wang.zig");

pub extern "wang_mem" fn wang_mem_reset() void;
pub extern "wang_mem" fn wang_mem_upload(lut_ptr: [*]const wang.Tile, grid_ptr: [*]const u8, cell_count: u64) void;
pub extern "wang_mem" fn wang_mem_verify(w: u64, h: u64, out_chk_ptr: *u64) u64;

var g_arena_buf: [2 * 1024 * 1024]u8 align(32) = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    wang_mem_reset();

    const tabs = wang.buildCompatTables();
    var hasher = std.crypto.hash.Blake3.init(.{});

    const sizes = [_][2]usize{
        .{ 10, 10 },
        .{ 12, 12 },
        .{ 14, 14 },
        .{ 16, 16 },
    };

    for (sizes, 0..) |sz, idx| {
        const w = sz[0];
        const h = sz[1];
        const out = wang.solveWangGrid(alloc, w, h, @intCast(idx * 3 + 1), &tabs) catch return 0;

        wang_mem_upload(&wang.JEANDEL_RAO_TILES, out.grid.ptr, @intCast(w * h));
        var chk: u64 = 0;
        const valid = wang_mem_verify(@intCast(w), @intCast(h), &chk);

        var words: [5]u64 = .{
            @intCast(w * h),
            valid,
            chk,
            out.backtracks,
            out.propagations,
        };
        hasher.update(std.mem.sliceAsBytes(&words));
        hasher.update(std.mem.sliceAsBytes(&out.tile_histogram));
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
