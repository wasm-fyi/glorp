const std = @import("std");
const otf = @import("otf_reader.zig");
const builder = @import("otf_builder.zig");
const buf_mod = @import("buffer.zig");
const shaper = @import("shaper.zig");
const corpus = @import("corpus.zig");

// Fixed 2 MiB arena reset on every benchmark() call for strict purity & idempotency
var g_arena_buf: [2 * 1024 * 1024]u8 = undefined;

inline fn mix64(h: u64, v: u64) u64 {
    var x = h ^ v;
    x *%= 0x100000001B3;
    x ^= x >> 33;
    return x;
}

fn verifyInvariants(font: *const otf.FontTables, buf: *buf_mod.GlyphBuffer) !void {
    // 1. Verify GSUB ligature collapse: "office" -> 'o', ffi_lig, 'c', 'e' (4 glyphs)
    const plan_liga = shaper.ShapePlan.compile(font, otf.TAG_LATN, &.{
        .{ .tag = otf.TAG_LIGA, .value = 1 },
        .{ .tag = otf.TAG_KERN, .value = 1 },
        .{ .tag = otf.TAG_MARK, .value = 1 },
        .{ .tag = otf.TAG_MKMK, .value = 1 },
    });
    _ = try shaper.shape(font, &plan_liga, buf, "office");
    if (buf.info.items.len != 4 or buf.info.items[1].codepoint != builder.GID_LIG_FFI) {
        return error.LigatureInvariantFailed;
    }

    // 2. Verify GPOS kerning: "AV" has negative kern adjustment (-92) applied to 'A'
    _ = try shaper.shape(font, &plan_liga, buf, "AV");
    const base_adv_a = font.getHMetric(builder.asciiGid('A')).advance;
    if (buf.pos.items[0].x_advance >= base_adv_a) {
        return error.KernInvariantFailed;
    }

    // 3. Verify Mark-to-Base + Mark-to-Mark stacking: "e\u0302\u0301" stacks acute higher than circumflex
    _ = try shaper.shape(font, &plan_liga, buf, "e\u{0302}\u{0301}");
    if (buf.pos.items.len != 3 or buf.pos.items[2].y_offset <= buf.pos.items[1].y_offset) {
        return error.MarkStackInvariantFailed;
    }
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    // 1. Build and parse complete binary SFNT/OTF font tables
    const font_bytes = try builder.buildFontBinary(allocator);
    const font = try otf.FontTables.parse(font_bytes);

    var buf = buf_mod.GlyphBuffer.init(allocator);
    try verifyInvariants(&font, &buf);

    // Pre-compile shaping plans for each corpus specimen
    var plans: [corpus.CORPUS.len]shaper.ShapePlan = undefined;
    for (corpus.CORPUS, 0..) |spec, i| {
        plans[i] = shaper.ShapePlan.compile(&font, spec.script, spec.features);
    }

    var acc: u64 = std.hash.Wyhash.hash(0x48425F4F545F5632, font_bytes);

    // Execute 36 full corpus shaping passes (216 paragraphs of UTF-8 -> cmap -> CCC reorder -> GSUB -> GPOS -> SIMD layout)
    var pass: u32 = 0;
    while (pass < 36) : (pass += 1) {
        for (corpus.CORPUS, 0..) |spec, i| {
            const stats = try shaper.shape(&font, &plans[i], &buf, spec.text);
            const layout = buf.computeSimdLayout();

            acc = mix64(acc, layout.layout_hash);
            acc = mix64(acc, @as(u64, @as(u32, @bitCast(layout.total_x_advance))));
            acc = mix64(acc, @as(u64, @as(u32, @bitCast(layout.max_x - layout.min_x))));
            acc = mix64(acc, @as(u64, @as(u32, @bitCast(layout.max_y - layout.min_y))));
            acc = mix64(acc, (@as(u64, stats.gsub_substitutions) << 32) | stats.gsub_ligatures);
            acc = mix64(acc, (@as(u64, stats.gsub_contextual_hits) << 32) | stats.gpos_kerns);
            acc = mix64(acc, (@as(u64, stats.gpos_marks) << 32) | @as(u32, @intCast(buf.info.items.len)));
        }
    }

    return acc;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch 0xDEAD_0000_0000_0001;
}
