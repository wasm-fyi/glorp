const std = @import("std");
const hologram = @import("hologram.zig");

// Static 256 KB scratch arena reset on every benchmark() call -> 0 imports, 100% idempotent
var arena_buf: [256 * 1024]u8 align(16) = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var h: u64 = 0x524159534F4D4D32; // "RAYSOMM2"

    h = hologram.runDiffractionScenes(alloc, h) catch return 0xDEAD0001;
    if ((h & 0xFFFF0000) == 0xDEAD0000) return h;

    fba.reset();
    h = hologram.runHologramSynthesis(alloc, h) catch return 0xDEAD0002;
    return h;
}
