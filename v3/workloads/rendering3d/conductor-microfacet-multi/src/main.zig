const std = @import("std");
const renderer = @import("renderer.zig");

extern "lut_mem" fn lut_mem_reset() void;

const ARENA_BYTES: usize = 512 * 1024;
var arena_mem: [ARENA_BYTES]u8 align(32) = undefined;

fn runPipeline() !u64 {
    lut_mem_reset();
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    const res = try renderer.runMicrofacetShowcase(alloc);

    var blake3 = std.crypto.hash.Blake3.init(.{});
    blake3.update(res.rgba);
    blake3.update(std.mem.asBytes(&res.stats));
    var digest: [32]u8 = undefined;
    blake3.final(&digest);

    var wy = std.hash.Wyhash.init(0x4E1721600C0A55ED);
    wy.update(&digest);
    wy.update(std.mem.asBytes(&res.stats));
    return wy.final();
}

export fn benchmark() u64 {
    return runPipeline() catch 0xDEAD_BEEF_CAFE_BABE;
}
