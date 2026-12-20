const std = @import("std");
const lattice = @import("lattice.zig");
const eppstein = @import("eppstein.zig");

/// 16 MiB static scratch arena reset on every benchmark() call for pure idempotency.
var arena_buf: [16 * 1024 * 1024]u8 align(16) = undefined;

fn decodeSuiteTail(alloc: std.mem.Allocator, stage: u32, acc: u64) u64 {
    if (stage >= 5) return acc;

    const frames: u32 = 18 + stage * 6;
    const beam: u32 = 6 + (stage % 3) * 2;
    const k_max: u32 = 48 + stage * 8;
    const seed: u64 = 0x517E8B1700000001 +% @as(u64, stage) *% 0x9E3779B97F4A7C15;

    const lat = lattice.buildRecognitionLattice(alloc, frames, beam, seed) catch @trap();
    const res = eppstein.decodeKBestEppstein(alloc, &lat, k_max) catch @trap();
    if (res.k_found < 16) @trap();

    var hasher = std.hash.Wyhash.init(acc);
    hasher.update(std.mem.asBytes(&res.k_found));
    hasher.update(std.mem.asBytes(&res.viterbi_best));
    hasher.update(std.mem.asBytes(&res.heap_nodes_used));
    for (res.costs) |c| hasher.update(std.mem.asBytes(&c));
    for (res.path_hashes) |ph| hasher.update(std.mem.asBytes(&ph));

    return @call(.always_tail, decodeSuiteTail, .{ alloc, stage + 1, hasher.final() });
}

export fn benchmark() callconv(.c) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    return decodeSuiteTail(fba.allocator(), 0, 0xD1CE5017E0001122);
}
