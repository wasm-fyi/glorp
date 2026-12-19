const std = @import("std");
const mem_mod = @import("merkle_mem.zig");
const trace_mod = @import("trace.zig");
const programs = @import("programs.zig");

var g_ram: mem_mod.PagedMemory = .{};
var g_core: trace_mod.ZkvmCore = .{};
var g_scratch: [65536]u8 align(16) = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_scratch);
    const alloc = fba.allocator();

    var hasher = std.crypto.hash.Blake3.init(.{});

    // Segment 1: RV32IM M-extension arithmetic + strided multi-page memory writes
    g_ram.reset();
    g_core.reset(0x1000);
    programs.loadMathAndPagingProgram(&g_ram, 0x1000);
    const root1_pre = g_ram.commitMerkleRoot();
    hasher.update(&root1_pre);

    g_core.run(&g_ram, 6000);
    const root1_post = g_ram.commitMerkleRoot();
    const trace1_digest = g_core.verifyTraceAndCommit();
    hasher.update(&root1_post);
    hasher.update(std.mem.asBytes(&trace1_digest));
    hasher.update(std.mem.asBytes(&g_core.cycle));

    // Segment 2: RV32IM guest insertion sort over 48 words + trace verification
    g_ram.reset();
    g_core.reset(0x2000);
    programs.loadSortProgram(&g_ram, 0x2000, 0x8000, 48);
    const root2_pre = g_ram.commitMerkleRoot();
    hasher.update(&root2_pre);

    g_core.run(&g_ram, 7500);
    const root2_post = g_ram.commitMerkleRoot();
    const trace2_digest = g_core.verifyTraceAndCommit();
    hasher.update(&root2_post);
    hasher.update(std.mem.asBytes(&trace2_digest));

    // Verify sorted invariant in guest RAM using FixedBufferAllocator copy
    const sorted = alloc.alloc(u32, 48) catch unreachable;
    for (0..48) |i| {
        sorted[i] = g_ram.readU32(0x8000 + @as(u32, @intCast(i * 4)));
    }
    const is_sorted = std.sort.isSorted(u32, sorted, {}, std.sort.asc(u32));
    const sorted_flag: u64 = @intFromBool(is_sorted);
    hasher.update(std.mem.asBytes(&sorted_flag));
    hasher.update(std.mem.asBytes(&g_ram.total_reads));
    hasher.update(std.mem.asBytes(&g_ram.total_writes));
    hasher.update(std.mem.asBytes(&g_ram.page_rehashes));

    var final_hash: [32]u8 = undefined;
    hasher.final(&final_hash);
    return std.mem.readInt(u64, final_hash[0..8], .little);
}
