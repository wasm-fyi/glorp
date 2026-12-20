const std = @import("std");
const otf = @import("otf_reader.zig");

pub const GlyphInfo = struct {
    codepoint: u32, // Unicode scalar before cmap, then glyph ID
    cluster: u32,
    glyph_class: otf.GlyphClass = .unclassified,
    mark_attach_class: u8 = 0,
    ccc: u8 = 0, // Canonical Combining Class
    lig_id: u8 = 0,
    lig_comp: u8 = 0,
    mask: u32 = 0xFFFF_FFFF,
};

pub const GlyphPos = struct {
    x_advance: i32 = 0,
    y_advance: i32 = 0,
    x_offset: i32 = 0,
    y_offset: i32 = 0,
    attach_chain: i16 = 0, // relative offset to base/mark glyph attached to (0 = none)
};

pub const RunLayout = struct {
    total_x_advance: i32,
    total_y_advance: i32,
    min_x: i32,
    max_x: i32,
    min_y: i32,
    max_y: i32,
    layout_hash: u64,
};

pub fn canonicalCombiningClass(cp: u32) u8 {
    return switch (cp) {
        0x0300...0x0303, 0x0308, 0x030C => 230, // Above
        0x0323 => 220, // Below
        0x0327 => 202, // Attached below
        else => 0,
    };
}

pub const GlyphBuffer = struct {
    allocator: std.mem.Allocator,
    info: std.ArrayListUnmanaged(GlyphInfo) = .empty,
    pos: std.ArrayListUnmanaged(GlyphPos) = .empty,
    next_lig_id: u8 = 1,

    pub fn init(allocator: std.mem.Allocator) GlyphBuffer {
        return .{ .allocator = allocator };
    }

    pub fn clear(self: *GlyphBuffer) void {
        self.info.items.len = 0;
        self.pos.items.len = 0;
        self.next_lig_id = 1;
    }

    pub fn allocLigId(self: *GlyphBuffer) u8 {
        const id = self.next_lig_id;
        self.next_lig_id = if (self.next_lig_id == 255) 1 else self.next_lig_id + 1;
        return id;
    }

    /// Decode UTF-8 input into Unicode scalar codepoints with byte-offset clusters.
    pub fn addUtf8(self: *GlyphBuffer, text: []const u8) !void {
        var i: usize = 0;
        while (i < text.len) {
            const b0 = text[i];
            var cp: u32 = 0;
            var step: usize = 1;
            if (b0 < 0x80) {
                cp = b0;
            } else if ((b0 & 0xE0) == 0xC0 and i + 1 < text.len) {
                cp = (@as(u32, b0 & 0x1F) << 6) | @as(u32, text[i + 1] & 0x3F);
                step = 2;
            } else if ((b0 & 0xF0) == 0xE0 and i + 2 < text.len) {
                cp = (@as(u32, b0 & 0x0F) << 12) |
                    (@as(u32, text[i + 1] & 0x3F) << 6) |
                    @as(u32, text[i + 2] & 0x3F);
                step = 3;
            } else if ((b0 & 0xF8) == 0xF0 and i + 3 < text.len) {
                cp = (@as(u32, b0 & 0x07) << 18) |
                    (@as(u32, text[i + 1] & 0x3F) << 12) |
                    (@as(u32, text[i + 2] & 0x3F) << 6) |
                    @as(u32, text[i + 3] & 0x3F);
                step = 4;
            } else {
                cp = 0xFFFD;
            }
            try self.info.append(self.allocator, .{
                .codepoint = cp,
                .cluster = @intCast(i),
                .ccc = canonicalCombiningClass(cp),
            });
            i += step;
        }
    }

    /// Unicode Canonical Ordering (HarfBuzz `hb_ot_shape_normalize` mark reordering):
    /// Stably sort contiguous runs of non-zero CCC combining marks in ascending CCC order.
    pub fn reorderMarks(self: *GlyphBuffer) void {
        const items = self.info.items;
        var i: usize = 0;
        while (i < items.len) {
            if (items[i].ccc == 0) {
                i += 1;
                continue;
            }
            const start = i;
            while (i < items.len and items[i].ccc != 0) : (i += 1) {}
            const end = i;
            // Stable insertion sort over [start, end)
            var j = start + 1;
            while (j < end) : (j += 1) {
                const key = items[j];
                var k = j;
                while (k > start and items[k - 1].ccc > key.ccc) : (k -= 1) {
                    items[k] = items[k - 1];
                }
                items[k] = key;
            }
        }
    }

    /// Map Unicode codepoints to glyph IDs via `cmap` and populate GDEF glyph properties.
    pub fn mapToGlyphs(self: *GlyphBuffer, font: *const otf.FontTables) void {
        for (self.info.items) |*gi| {
            const gid = font.mapCodepoint(gi.codepoint);
            gi.codepoint = gid;
            gi.glyph_class = font.getGlyphClass(gid);
            gi.mark_attach_class = font.getMarkAttachClass(gid);
        }
    }

    pub fn refreshGlyphProps(self: *GlyphBuffer, idx: usize, font: *const otf.FontTables) void {
        const gid: u16 = @intCast(self.info.items[idx].codepoint);
        self.info.items[idx].glyph_class = font.getGlyphClass(gid);
        self.info.items[idx].mark_attach_class = font.getMarkAttachClass(gid);
    }

    /// Initialize position array from `hmtx` advance widths.
    pub fn initPositions(self: *GlyphBuffer, font: *const otf.FontTables) !void {
        try self.pos.resize(self.allocator, self.info.items.len);
        for (self.info.items, self.pos.items) |gi, *gp| {
            const hm = font.getHMetric(@intCast(gi.codepoint));
            gp.* = .{
                .x_advance = hm.advance,
                .y_advance = 0,
                .x_offset = 0,
                .y_offset = 0,
                .attach_chain = 0,
            };
        }
    }

    /// Check if glyph at `idx` should be skipped under OpenType `LookupFlag`.
    pub inline fn shouldSkip(self: *const GlyphBuffer, idx: usize, flag: otf.LookupFlag) bool {
        const gi = self.info.items[idx];
        if (flag.ignore_base_glyphs and gi.glyph_class == .base) return true;
        if (flag.ignore_ligatures and gi.glyph_class == .ligature) return true;
        if (flag.ignore_marks and gi.glyph_class == .mark) return true;
        if (flag.mark_attachment_type != 0 and gi.glyph_class == .mark) {
            if (gi.mark_attach_class != flag.mark_attachment_type) return true;
        }
        return false;
    }

    pub fn nextMatching(self: *const GlyphBuffer, start: usize, flag: otf.LookupFlag) ?usize {
        var i = start;
        while (i < self.info.items.len) : (i += 1) {
            if (!self.shouldSkip(i, flag)) return i;
        }
        return null;
    }

    pub fn prevMatching(self: *const GlyphBuffer, before: usize, flag: otf.LookupFlag) ?usize {
        var i = before;
        while (i > 0) {
            i -= 1;
            if (!self.shouldSkip(i, flag)) return i;
        }
        return null;
    }

    /// Replace 1 glyph at `idx` with `new_glyphs` (GSUB Type 2 Multiple Substitution).
    pub fn replaceOneWithMany(
        self: *GlyphBuffer,
        idx: usize,
        new_glyphs: []const u16,
        font: *const otf.FontTables,
    ) !void {
        if (new_glyphs.len == 0) return;
        const orig = self.info.items[idx];
        if (new_glyphs.len == 1) {
            self.info.items[idx].codepoint = new_glyphs[0];
            self.refreshGlyphProps(idx, font);
            return;
        }
        const extra = new_glyphs.len - 1;
        const old_len = self.info.items.len;
        try self.info.resize(self.allocator, old_len + extra);
        // Shift tail right
        var k: usize = old_len;
        while (k > idx + 1) {
            k -= 1;
            self.info.items[k + extra] = self.info.items[k];
        }
        for (new_glyphs, 0..) |g, m| {
            self.info.items[idx + m] = .{
                .codepoint = g,
                .cluster = orig.cluster,
                .glyph_class = font.getGlyphClass(g),
                .mark_attach_class = font.getMarkAttachClass(g),
                .ccc = 0,
                .lig_id = orig.lig_id,
                .lig_comp = @intCast(m),
                .mask = orig.mask,
            };
        }
    }

    /// Collapse matched component indices `match_indices[0..comp_count]` into `lig_glyph`,
    /// preserving interleaved marks and tagging each interleaved mark with `(lig_id, lig_comp)`.
    pub fn applyLigature(
        self: *GlyphBuffer,
        match_indices: []const usize,
        lig_glyph: u16,
        font: *const otf.FontTables,
    ) void {
        const first_idx = match_indices[0];
        const last_idx = match_indices[match_indices.len - 1];
        const lig_id = self.allocLigId();

        // Merge cluster IDs to minimum cluster across all participating components
        var min_cluster = self.info.items[first_idx].cluster;
        for (match_indices[1..]) |mi| {
            if (self.info.items[mi].cluster < min_cluster) {
                min_cluster = self.info.items[mi].cluster;
            }
        }

        // Replace first component with ligature glyph
        self.info.items[first_idx].codepoint = lig_glyph;
        self.info.items[first_idx].cluster = min_cluster;
        self.info.items[first_idx].lig_id = lig_id;
        self.info.items[first_idx].lig_comp = 0;
        self.refreshGlyphProps(first_idx, font);

        // Compact range (first_idx + 1 .. last_idx]: drop matched components, keep interleaved marks
        // and assign each mark its component index (1-based: 0..comp_count-1)
        var write_pos = first_idx + 1;
        var comp_cursor: usize = 1;
        var read_pos = first_idx + 1;
        while (read_pos <= last_idx) : (read_pos += 1) {
            if (comp_cursor < match_indices.len and read_pos == match_indices[comp_cursor]) {
                comp_cursor += 1;
                continue;
            }
            // Interleaved mark belongs to component (comp_cursor - 1)
            var mk = self.info.items[read_pos];
            mk.cluster = min_cluster;
            mk.lig_id = lig_id;
            mk.lig_comp = @intCast(comp_cursor - 1);
            self.info.items[write_pos] = mk;
            write_pos += 1;
        }

        // Also update any marks immediately trailing last_idx so they attach to last component
        const tail_start = last_idx + 1;
        const removed = tail_start - write_pos;
        if (removed > 0) {
            const old_len = self.info.items.len;
            var r = tail_start;
            var w = write_pos;
            while (r < old_len) : ({
                r += 1;
                w += 1;
            }) {
                self.info.items[w] = self.info.items[r];
            }
            self.info.items.len = old_len - removed;
        }

        // Tag immediately following marks as attached to the final component of this ligature
        var t = write_pos;
        while (t < self.info.items.len and self.info.items[t].glyph_class == .mark) : (t += 1) {
            self.info.items[t].cluster = min_cluster;
            self.info.items[t].lig_id = lig_id;
            self.info.items[t].lig_comp = @intCast(match_indices.len - 1);
        }
    }

    /// Resolve GPOS mark attachment chains into final screen-space offsets (HarfBuzz `propagate_attachment_offsets`).
    pub fn propagateAttachments(self: *GlyphBuffer) void {
        const n = self.pos.items.len;
        for (0..n) |i| {
            const chain = self.pos.items[i].attach_chain;
            if (chain == 0) continue;
            // Walk chain back to root base/ligature, accumulating relative advances & offsets
            var acc_x: i32 = self.pos.items[i].x_offset;
            var acc_y: i32 = self.pos.items[i].y_offset;
            var cur: usize = i;
            var hops: u8 = 0;
            while (hops < 8) : (hops += 1) {
                const c = self.pos.items[cur].attach_chain;
                if (c == 0) break;
                const target_i32 = @as(i32, @intCast(cur)) + @as(i32, c);
                if (target_i32 < 0 or target_i32 >= @as(i32, @intCast(n))) break;
                const target: usize = @intCast(target_i32);

                // Subtract advances between target and cur (in LTR)
                var k = target;
                while (k < cur) : (k += 1) {
                    acc_x -= self.pos.items[k].x_advance;
                    acc_y -= self.pos.items[k].y_advance;
                }
                acc_x += self.pos.items[target].x_offset;
                acc_y += self.pos.items[target].y_offset;
                cur = target;
            }
            self.pos.items[i].x_offset = acc_x;
            self.pos.items[i].y_offset = acc_y;
            self.pos.items[i].attach_chain = 0;
        }
    }

    /// SIMD128 (`@Vector(4, i32)`) batch prefix-sum pen layout, bounding box, and run checksum.
    pub fn computeSimdLayout(self: *const GlyphBuffer) RunLayout {
        const Vec4i = @Vector(4, i32);
        const n = self.pos.items.len;
        var pen_x: i32 = 0;
        var pen_y: i32 = 0;

        var v_min_x: Vec4i = @splat(0x7FFF_FFFF);
        var v_max_x: Vec4i = @splat(-0x7FFF_FFFF);
        var v_min_y: Vec4i = @splat(0x7FFF_FFFF);
        var v_max_y: Vec4i = @splat(-0x7FFF_FFFF);
        var v_hash: @Vector(4, u32) = .{ 0x811C9DC5, 0x9E3779B9, 0x85EBCA6B, 0xC2B2AE35 };
        const v_prime: @Vector(4, u32) = @splat(16777619);

        var i: usize = 0;
        while (i + 4 <= n) : (i += 4) {
            const p0 = self.pos.items[i];
            const p1 = self.pos.items[i + 1];
            const p2 = self.pos.items[i + 2];
            const p3 = self.pos.items[i + 3];

            const adv_x: Vec4i = .{ p0.x_advance, p1.x_advance, p2.x_advance, p3.x_advance };
            const adv_y: Vec4i = .{ p0.y_advance, p1.y_advance, p2.y_advance, p3.y_advance };
            const off_x: Vec4i = .{ p0.x_offset, p1.x_offset, p2.x_offset, p3.x_offset };
            const off_y: Vec4i = .{ p0.y_offset, p1.y_offset, p2.y_offset, p3.y_offset };

            // SIMD exclusive prefix sum across 4 lanes using lane shuffles
            const zero: Vec4i = @splat(0);
            const s1_x = adv_x + @shuffle(i32, zero, adv_x, @Vector(4, i32){ 0, -1, -2, -3 });
            const inc_x = s1_x + @shuffle(i32, zero, s1_x, @Vector(4, i32){ 0, 0, -1, -2 });
            const exc_x = @shuffle(i32, zero, inc_x, @Vector(4, i32){ 0, -1, -2, -3 }) + @as(Vec4i, @splat(pen_x));

            const s1_y = adv_y + @shuffle(i32, zero, adv_y, @Vector(4, i32){ 0, -1, -2, -3 });
            const inc_y = s1_y + @shuffle(i32, zero, s1_y, @Vector(4, i32){ 0, 0, -1, -2 });
            const exc_y = @shuffle(i32, zero, inc_y, @Vector(4, i32){ 0, -1, -2, -3 }) + @as(Vec4i, @splat(pen_y));

            const draw_x = exc_x + off_x;
            const draw_y = exc_y + off_y;
            const end_x = draw_x + adv_x;

            v_min_x = @min(v_min_x, @min(draw_x, end_x));
            v_max_x = @max(v_max_x, @max(draw_x, end_x));
            v_min_y = @min(v_min_y, draw_y);
            v_max_y = @max(v_max_y, draw_y);

            const gids: @Vector(4, u32) = .{
                self.info.items[i].codepoint,
                self.info.items[i + 1].codepoint,
                self.info.items[i + 2].codepoint,
                self.info.items[i + 3].codepoint,
            };
            const clusters: @Vector(4, u32) = .{
                self.info.items[i].cluster,
                self.info.items[i + 1].cluster,
                self.info.items[i + 2].cluster,
                self.info.items[i + 3].cluster,
            };
            const dx_u: @Vector(4, u32) = @bitCast(draw_x);
            const dy_u: @Vector(4, u32) = @bitCast(draw_y);
            v_hash = (v_hash ^ gids) *% v_prime;
            v_hash = (v_hash ^ clusters) *% v_prime;
            v_hash = (v_hash ^ dx_u) *% v_prime;
            v_hash = (v_hash ^ dy_u) *% v_prime;

            pen_x += inc_x[3];
            pen_y += inc_y[3];
        }

        var min_x = @reduce(.Min, v_min_x);
        var max_x = @reduce(.Max, v_max_x);
        var min_y = @reduce(.Min, v_min_y);
        var max_y = @reduce(.Max, v_max_y);

        var h64: u64 = (@as(u64, v_hash[0]) << 32) | @as(u64, v_hash[1]);
        h64 ^= ((@as(u64, v_hash[2]) << 32) | @as(u64, v_hash[3])) *% 0x9E3779B97F4A7C15;

        while (i < n) : (i += 1) {
            const p = self.pos.items[i];
            const gi = self.info.items[i];
            const dx = pen_x + p.x_offset;
            const dy = pen_y + p.y_offset;
            const ex = dx + p.x_advance;
            min_x = @min(min_x, @min(dx, ex));
            max_x = @max(max_x, @max(dx, ex));
            min_y = @min(min_y, dy);
            max_y = @max(max_y, dy);

            h64 ^= gi.codepoint;
            h64 *%= 1099511628211;
            h64 ^= gi.cluster;
            h64 *%= 1099511628211;
            h64 ^= @as(u32, @bitCast(dx));
            h64 *%= 1099511628211;
            h64 ^= @as(u32, @bitCast(dy));
            h64 *%= 1099511628211;

            pen_x += p.x_advance;
            pen_y += p.y_advance;
        }

        if (n == 0) {
            min_x = 0;
            max_x = 0;
            min_y = 0;
            max_y = 0;
        }

        return .{
            .total_x_advance = pen_x,
            .total_y_advance = pen_y,
            .min_x = min_x,
            .max_x = max_x,
            .min_y = min_y,
            .max_y = max_y,
            .layout_hash = h64,
        };
    }
};
