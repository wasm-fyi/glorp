const std = @import("std");
const parser = @import("parser.zig");
const raster = @import("raster.zig");
const corpus = @import("corpus.zig");

var g_arena_buf: [256 * 1024]u8 = undefined;
var g_prog: parser.GerberProgram = undefined;

fn runLayer(script: []const u8, fba: *std.heap.FixedBufferAllocator, hasher: *std.hash.XxHash64) !void {
    fba.reset();
    parser.parseGerber(script, &g_prog);
    var comp = try raster.Compositor.init(fba.allocator());
    const stats = comp.execute(&g_prog);

    if (stats.final_copper_pixels == 0 or stats.dark_hits == 0 or stats.clear_hits == 0) {
        return error.InvalidRasterOutput;
    }

    hasher.update(comp.fb);
    var meta_words = [6]u64{
        g_prog.macro_count,
        g_prog.aperture_count,
        g_prog.cmd_count,
        stats.dark_hits,
        stats.clear_hits,
        stats.final_copper_pixels,
    };
    hasher.update(std.mem.sliceAsBytes(&meta_words));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    var hasher = std.hash.XxHash64.init(0x274A_CAFE_BABE_0001);

    runLayer(corpus.TOP_COPPER_GERBER, &fba, &hasher) catch return 0xDEAD0001;
    runLayer(corpus.BOTTOM_COPPER_GERBER, &fba, &hasher) catch return 0xDEAD0002;

    return hasher.final();
}
