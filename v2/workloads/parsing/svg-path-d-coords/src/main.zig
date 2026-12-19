const std = @import("std");
const svg = @import("svg_path.zig");

var g_arena_buf: [2 * 1024 * 1024]u8 = undefined;

const PATH_CORPUS = [_][]const u8{
    // Compressed arc flags (0150,-25 -> large_arc=0, sweep=1, x=50, y=-25)
    "M10,80a25,25-30 0150,-25 25,25-30 0150,-25 25,25-30 1050,-25z",
    // Implicit lineto coordinates after M/m + decimals without leading zero
    "M10 10 25.5.25-.5-10.25m5,5 12-4-6,18z",
    // Smooth cubic & quadratic curves (C/S/Q/T)
    "M0,100 C20,0 80,0 100,100 S180,200 200,100 Q250,20 300,100 T400,100",
    // Horizontal/vertical relative chains + scientific notation
    "M1e2,2.5e1h50v-12.5h-25V0H0Z",
    // Realistic UI icon glyph path (gear/cog + inner cutout)
    "M12 2a10 10 0 1010 10A10.011 10.011 0 0012 2zm0 16a6 6 0 116-6 6.007 6.007 0 01-6 6z",
    // Complex vector illustration fragment
    "M32.4-14.8c4.2-3.1 10.5-2.7 14.1 1.1s3.2 9.9-.9 13.4l-18.3 15.2q-4.5 3.7-9.8 1.2t-6.1-8.4v-11.5z",
};

fn verifyKat(allocator: std.mem.Allocator) !bool {
    var segs: std.ArrayList(svg.Segment) = .empty;
    defer segs.deinit(allocator);
    const sum = try svg.parseSvgPath(allocator, "M10,80a25,25-30 0150,-25z", &segs);
    if (sum.seg_count != 3 or sum.arc_count != 1 or sum.error_count != 0) return false;
    const arc = segs.items[1];
    if (arc.kind != .arc_to) return false;
    if ((arc.flags & 1) != 0 or (arc.flags & 2) == 0) return false; // large_arc=0, sweep=1
    if (arc.x != 60.0 or arc.y != 55.0 or arc.x2 != -30.0) return false;
    return true;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    if (!try verifyKat(allocator)) return 0xDEAD0001;

    var hasher = std.hash.Fnv1a_64.init();
    var segs: std.ArrayList(svg.Segment) = .empty;
    defer segs.deinit(allocator);

    for (0..64) |round| {
        for (PATH_CORPUS) |path_d| {
            segs.clearRetainingCapacity();
            const sum = try svg.parseSvgPath(allocator, path_d, &segs);

            var hdr: [16]u8 = undefined;
            std.mem.writeInt(u32, hdr[0..4], sum.seg_count, .little);
            std.mem.writeInt(u32, hdr[4..8], sum.subpath_count, .little);
            std.mem.writeInt(u32, hdr[8..12], sum.arc_count, .little);
            std.mem.writeInt(u32, hdr[12..16], sum.error_count, .little);
            hasher.update(&hdr);

            var bbuf: [32]u8 = undefined;
            std.mem.writeInt(i64, bbuf[0..8], @intFromFloat(@round(sum.min_x * 100.0)), .little);
            std.mem.writeInt(i64, bbuf[8..16], @intFromFloat(@round(sum.min_y * 100.0)), .little);
            std.mem.writeInt(i64, bbuf[16..24], @intFromFloat(@round(sum.max_x * 100.0)), .little);
            std.mem.writeInt(i64, bbuf[24..32], @intFromFloat(@round(sum.max_y * 100.0)), .little);
            hasher.update(&bbuf);

            for (segs.items) |seg| {
                // Exercise sign-ext via @as(i32, seg.flags)
                const sflags: i32 = seg.flags;
                var sbuf: [21]u8 = undefined;
                sbuf[0] = @intFromEnum(seg.kind);
                std.mem.writeInt(i32, sbuf[1..5], sflags, .little);
                std.mem.writeInt(i64, sbuf[5..13], @intFromFloat(@round(seg.x * 100.0)), .little);
                std.mem.writeInt(i64, sbuf[13..21], @intFromFloat(@round(seg.y * 100.0)), .little);
                hasher.update(&sbuf);
            }
        }
        var rbuf: [8]u8 = undefined;
        std.mem.writeInt(u64, &rbuf, round, .little);
        hasher.update(&rbuf);
    }

    return hasher.final();
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch 0xDEAD0002;
}
