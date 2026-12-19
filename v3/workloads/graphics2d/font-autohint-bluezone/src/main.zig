const std = @import("std");
const types = @import("types.zig");
const blues = @import("blues.zig");
const stems = @import("stems.zig");
const gridfit = @import("gridfit.zig");
const corpus = @import("corpus.zig");

extern fn hint_mem_reset() void;
extern fn hint_mem_store_blues(src: u64, bytes: u64) void;
extern fn hint_mem_store_glyph(slot: u64, src: u64, bytes: u64) void;
extern fn hint_mem_hash_all() u64;

fn hashGlyphTail(pts: []const types.GlyphPoint, idx: usize, h: u64) u64 {
    if (idx >= pts.len) return h;
    const p = pts[idx];
    const qx: i32 = @intFromFloat(@floor(p.fx * 64.0 + 0.5));
    const qy: i32 = @intFromFloat(@floor(p.fy * 64.0 + 0.5));
    const packed_val: u64 = (@as(u64, @as(u32, @bitCast(qx))) << 32) | @as(u64, @as(u32, @bitCast(qy)));
    const nh = (h ^ packed_val) *% 1099511628211;
    return @call(.always_tail, hashGlyphTail, .{ pts, idx + 1, nh });
}

export fn benchmark() u64 {
    hint_mem_reset();

    var glyphs: [12]types.GlyphOutline = undefined;
    corpus.buildLatinCorpus(&glyphs);

    var metrics = blues.calibrateBlueZones(&glyphs, 1000.0);
    const ppems = [_]f32{ 11.0, 14.0, 18.0, 24.0 };

    var h: u64 = 14695981039346656037;
    var slot: u64 = 0;

    for (ppems) |ppem| {
        blues.scaleBlueZones(&metrics, ppem);
        hint_mem_store_blues(@intFromPtr(&metrics.blues), @sizeOf(@TypeOf(metrics.blues)));

        const scale = ppem / metrics.upem;
        for (glyphs) |g_orig| {
            var g = g_orig;

            var h_hints = stems.extractSegments(&g, false);
            stems.linkSegments(&h_hints, metrics.std_width_h);
            stems.buildAndHintEdges(&h_hints, &metrics, ppem);
            gridfit.applyAxisGridFit(&g, &h_hints, scale);

            var v_hints = stems.extractSegments(&g, true);
            stems.linkSegments(&v_hints, metrics.std_width_v);
            stems.buildAndHintEdges(&v_hints, &metrics, ppem);
            gridfit.applyAxisGridFit(&g, &v_hints, scale);

            const copy_bytes: u64 = @intCast(g.n_pts * @sizeOf(types.GlyphPoint));
            hint_mem_store_glyph(slot % 64, @intFromPtr(&g.pts), copy_bytes);
            slot += 1;

            h = hashGlyphTail(g.pts[0..g.n_pts], 0, h);
            h = (h ^ @as(u64, h_hints.n_edges)) *% 1099511628211;
            h = (h ^ @as(u64, v_hints.n_edges)) *% 1099511628211;
        }
    }

    const mem1_hash = hint_mem_hash_all();
    h = std.hash.Wyhash.hash(h, std.mem.asBytes(&mem1_hash));
    return h;
}
