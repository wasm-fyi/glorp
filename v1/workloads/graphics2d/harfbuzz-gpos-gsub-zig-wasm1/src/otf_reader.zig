const std = @import("std");

pub const Tag = u32;

pub inline fn makeTag(comptime s: *const [4]u8) Tag {
    return (@as(u32, s[0]) << 24) |
        (@as(u32, s[1]) << 16) |
        (@as(u32, s[2]) << 8) |
        @as(u32, s[3]);
}

pub const TAG_CMAP = makeTag("cmap");
pub const TAG_HMTX = makeTag("hmtx");
pub const TAG_GDEF = makeTag("GDEF");
pub const TAG_GSUB = makeTag("GSUB");
pub const TAG_GPOS = makeTag("GPOS");

pub const TAG_DFLT = makeTag("DFLT");
pub const TAG_LATN = makeTag("latn");
pub const TAG_CCMP = makeTag("ccmp");
pub const TAG_LIGA = makeTag("liga");
pub const TAG_DLIG = makeTag("dlig");
pub const TAG_CLIG = makeTag("clig");
pub const TAG_CALT = makeTag("calt");
pub const TAG_SMCP = makeTag("smcp");
pub const TAG_SALT = makeTag("salt");
pub const TAG_KERN = makeTag("kern");
pub const TAG_MARK = makeTag("mark");
pub const TAG_MKMK = makeTag("mkmk");
pub const TAG_DIST = makeTag("dist");

pub const GlyphClass = enum(u8) {
    unclassified = 0,
    base = 1,
    ligature = 2,
    mark = 3,
    component = 4,
};

pub const LookupFlag = packed struct(u16) {
    right_to_left: bool = false,
    ignore_base_glyphs: bool = false,
    ignore_ligatures: bool = false,
    ignore_marks: bool = false,
    use_mark_filtering_set: bool = false,
    reserved: u3 = 0,
    mark_attachment_type: u8 = 0,
};

pub const ValueFormat = packed struct(u16) {
    x_placement: bool = false,
    y_placement: bool = false,
    x_advance: bool = false,
    y_advance: bool = false,
    x_pla_device: bool = false,
    y_pla_device: bool = false,
    x_adv_device: bool = false,
    y_adv_device: bool = false,
    reserved: u8 = 0,

    pub inline fn byteSize(self: ValueFormat) usize {
        const raw: u16 = @bitCast(self);
        return @as(usize, @popCount(raw & 0x00FF)) * 2;
    }
};

pub const ValueRecord = struct {
    x_placement: i16 = 0,
    y_placement: i16 = 0,
    x_advance: i16 = 0,
    y_advance: i16 = 0,
};

pub const Anchor = struct {
    x: i16,
    y: i16,
};

pub const BinView = struct {
    data: []const u8,

    pub inline fn readU16(self: BinView, off: usize) ?u16 {
        if (off + 2 > self.data.len) return null;
        return std.mem.readInt(u16, self.data[off..][0..2], .big);
    }

    pub inline fn readI16(self: BinView, off: usize) ?i16 {
        if (off + 2 > self.data.len) return null;
        return std.mem.readInt(i16, self.data[off..][0..2], .big);
    }

    pub inline fn readU32(self: BinView, off: usize) ?u32 {
        if (off + 4 > self.data.len) return null;
        return std.mem.readInt(u32, self.data[off..][0..4], .big);
    }

    pub inline fn sub(self: BinView, off: usize) ?BinView {
        if (off > self.data.len) return null;
        return .{ .data = self.data[off..] };
    }

    pub inline fn slice(self: BinView, off: usize, len: usize) ?BinView {
        if (off + len > self.data.len) return null;
        return .{ .data = self.data[off .. off + len] };
    }
};

pub const FontTables = struct {
    sfnt: BinView,
    cmap: BinView,
    hmtx: BinView,
    gdef: BinView,
    gsub: BinView,
    gpos: BinView,
    num_glyphs: u16,

    pub fn parse(bytes: []const u8) !FontTables {
        const sfnt = BinView{ .data = bytes };
        const sfnt_version = sfnt.readU32(0) orelse return error.InvalidSfnt;
        if (sfnt_version != 0x00010000 and sfnt_version != makeTag("OTTO")) {
            return error.InvalidSfnt;
        }
        const num_tables = sfnt.readU16(4) orelse return error.InvalidSfnt;

        var cmap: ?BinView = null;
        var hmtx: ?BinView = null;
        var gdef: ?BinView = null;
        var gsub: ?BinView = null;
        var gpos: ?BinView = null;

        var i: usize = 0;
        while (i < num_tables) : (i += 1) {
            const rec_off = 12 + i * 16;
            const tag = sfnt.readU32(rec_off) orelse return error.InvalidSfnt;
            const offset = sfnt.readU32(rec_off + 8) orelse return error.InvalidSfnt;
            const length = sfnt.readU32(rec_off + 12) orelse return error.InvalidSfnt;
            const tbl = sfnt.slice(offset, length) orelse return error.InvalidSfnt;
            switch (tag) {
                TAG_CMAP => cmap = tbl,
                TAG_HMTX => hmtx = tbl,
                TAG_GDEF => gdef = tbl,
                TAG_GSUB => gsub = tbl,
                TAG_GPOS => gpos = tbl,
                else => {},
            }
        }

        const hmtx_v = hmtx orelse return error.MissingHmtx;
        return .{
            .sfnt = sfnt,
            .cmap = cmap orelse return error.MissingCmap,
            .hmtx = hmtx_v,
            .gdef = gdef orelse return error.MissingGdef,
            .gsub = gsub orelse return error.MissingGsub,
            .gpos = gpos orelse return error.MissingGpos,
            .num_glyphs = @intCast(hmtx_v.data.len / 4),
        };
    }

    /// Lookup glyph ID via OpenType `cmap` Format 4 subtable using binary search over segments.
    pub fn mapCodepoint(self: *const FontTables, cp: u32) u16 {
        if (cp > 0xFFFF) return 0;
        const c16: u16 = @intCast(cp);
        const num_subtables = self.cmap.readU16(2) orelse return 0;
        var sub_off: ?usize = null;
        var i: usize = 0;
        while (i < num_subtables) : (i += 1) {
            const rec = 4 + i * 8;
            const plat = self.cmap.readU16(rec) orelse continue;
            const enc = self.cmap.readU16(rec + 2) orelse continue;
            const off = self.cmap.readU32(rec + 4) orelse continue;
            if ((plat == 3 and enc == 1) or (plat == 0 and enc == 3)) {
                sub_off = off;
                break;
            }
        }
        const s = self.cmap.sub(sub_off orelse return 0) orelse return 0;
        const format = s.readU16(0) orelse return 0;
        if (format != 4) return 0;

        const seg_count_x2 = s.readU16(6) orelse return 0;
        const seg_count: usize = seg_count_x2 / 2;
        const end_off: usize = 14;
        const start_off: usize = end_off + seg_count_x2 + 2;
        const delta_off: usize = start_off + seg_count_x2;
        const range_off: usize = delta_off + seg_count_x2;

        // Binary search for first segment where endCode >= c16
        var lo: usize = 0;
        var hi: usize = seg_count;
        while (lo < hi) {
            const mid = lo + ((hi - lo) >> 1);
            const end_code = s.readU16(end_off + mid * 2) orelse return 0;
            if (end_code < c16) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if (lo >= seg_count) return 0;

        const start_code = s.readU16(start_off + lo * 2) orelse return 0;
        if (c16 < start_code) return 0;

        const id_delta = s.readI16(delta_off + lo * 2) orelse return 0;
        const id_range_offset = s.readU16(range_off + lo * 2) orelse return 0;

        if (id_range_offset == 0) {
            const sum: i32 = @as(i32, c16) + @as(i32, id_delta);
            return @intCast(@as(u32, @bitCast(sum)) & 0xFFFF);
        } else {
            const ptr_pos = range_off + lo * 2 + id_range_offset + @as(usize, c16 - start_code) * 2;
            const raw = s.readU16(ptr_pos) orelse return 0;
            if (raw == 0) return 0;
            const sum: i32 = @as(i32, raw) + @as(i32, id_delta);
            return @intCast(@as(u32, @bitCast(sum)) & 0xFFFF);
        }
    }

    pub fn getHMetric(self: *const FontTables, gid: u16) struct { advance: i16, lsb: i16 } {
        const off: usize = @as(usize, gid) * 4;
        const adv = self.hmtx.readU16(off) orelse 500;
        const lsb = self.hmtx.readI16(off + 2) orelse 0;
        return .{ .advance = @intCast(@min(adv, 32767)), .lsb = lsb };
    }

    pub fn getGlyphClass(self: *const FontTables, gid: u16) GlyphClass {
        const off = self.gdef.readU16(4) orelse return .unclassified;
        if (off == 0) return .unclassified;
        const cd = self.gdef.sub(off) orelse return .unclassified;
        const cls = lookupClassDef(cd, gid);
        return switch (cls) {
            1 => .base,
            2 => .ligature,
            3 => .mark,
            4 => .component,
            else => .unclassified,
        };
    }

    pub fn getMarkAttachClass(self: *const FontTables, gid: u16) u8 {
        const off = self.gdef.readU16(10) orelse return 0;
        if (off == 0) return 0;
        const cd = self.gdef.sub(off) orelse return 0;
        return @intCast(lookupClassDef(cd, gid) & 0xFF);
    }
};

/// OpenType Coverage table lookup (Format 1 sorted glyph array, Format 2 sorted ranges).
pub fn lookupCoverage(cov: BinView, gid: u16) ?u16 {
    const fmt = cov.readU16(0) orelse return null;
    if (fmt == 1) {
        const count = cov.readU16(2) orelse return null;
        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = lo + ((hi - lo) >> 1);
            const g = cov.readU16(4 + mid * 2) orelse return null;
            if (g < gid) {
                lo = mid + 1;
            } else if (g > gid) {
                hi = mid;
            } else {
                return @intCast(mid);
            }
        }
        return null;
    } else if (fmt == 2) {
        const count = cov.readU16(2) orelse return null;
        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = lo + ((hi - lo) >> 1);
            const rec = 4 + mid * 6;
            const start_g = cov.readU16(rec) orelse return null;
            const end_g = cov.readU16(rec + 2) orelse return null;
            if (gid < start_g) {
                hi = mid;
            } else if (gid > end_g) {
                lo = mid + 1;
            } else {
                const start_idx = cov.readU16(rec + 4) orelse return null;
                return start_idx + (gid - start_g);
            }
        }
        return null;
    }
    return null;
}

/// OpenType ClassDef table lookup (Format 1 dense array, Format 2 sorted ranges).
pub fn lookupClassDef(cd: BinView, gid: u16) u16 {
    const fmt = cd.readU16(0) orelse return 0;
    if (fmt == 1) {
        const start_g = cd.readU16(2) orelse return 0;
        const count = cd.readU16(4) orelse return 0;
        if (gid < start_g or gid >= start_g + count) return 0;
        return cd.readU16(6 + @as(usize, gid - start_g) * 2) orelse 0;
    } else if (fmt == 2) {
        const count = cd.readU16(2) orelse return 0;
        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = lo + ((hi - lo) >> 1);
            const rec = 4 + mid * 6;
            const start_g = cd.readU16(rec) orelse return 0;
            const end_g = cd.readU16(rec + 2) orelse return 0;
            if (gid < start_g) {
                hi = mid;
            } else if (gid > end_g) {
                lo = mid + 1;
            } else {
                return cd.readU16(rec + 4) orelse 0;
            }
        }
        return 0;
    }
    return 0;
}

pub fn readValueRecord(v: BinView, off: usize, fmt: ValueFormat) ValueRecord {
    var rec = ValueRecord{};
    var pos = off;
    if (fmt.x_placement) {
        rec.x_placement = v.readI16(pos) orelse 0;
        pos += 2;
    }
    if (fmt.y_placement) {
        rec.y_placement = v.readI16(pos) orelse 0;
        pos += 2;
    }
    if (fmt.x_advance) {
        rec.x_advance = v.readI16(pos) orelse 0;
        pos += 2;
    }
    if (fmt.y_advance) {
        rec.y_advance = v.readI16(pos) orelse 0;
        pos += 2;
    }
    return rec;
}

pub fn readAnchor(base: BinView, rel_off: u16) ?Anchor {
    if (rel_off == 0) return null;
    const a = base.sub(rel_off) orelse return null;
    const fmt = a.readU16(0) orelse return null;
    if (fmt < 1 or fmt > 3) return null;
    return .{
        .x = a.readI16(2) orelse return null,
        .y = a.readI16(4) orelse return null,
    };
}

/// Resolve a ScriptTag + LangSysTag in a GSUB/GPOS table and return the FeatureIndex list.
pub fn findLangSys(layout: BinView, script_tag: Tag, lang_tag: ?Tag) ?BinView {
    const sl_off = layout.readU16(4) orelse return null;
    const sl = layout.sub(sl_off) orelse return null;
    const script_count = sl.readU16(0) orelse return null;

    var script_off: ?u16 = null;
    var dflt_off: ?u16 = null;
    var i: usize = 0;
    while (i < script_count) : (i += 1) {
        const rec = 2 + i * 6;
        const tag = sl.readU32(rec) orelse continue;
        const off = sl.readU16(rec + 4) orelse continue;
        if (tag == script_tag) {
            script_off = off;
            break;
        }
        if (tag == TAG_DFLT) dflt_off = off;
    }
    const sc = sl.sub(script_off orelse dflt_off orelse return null) orelse return null;
    const def_lang_off = sc.readU16(0) orelse 0;
    if (lang_tag) |lt| {
        const lang_count = sc.readU16(2) orelse 0;
        var j: usize = 0;
        while (j < lang_count) : (j += 1) {
            const rec = 4 + j * 6;
            const tag = sc.readU32(rec) orelse continue;
            const off = sc.readU16(rec + 4) orelse continue;
            if (tag == lt) return sc.sub(off);
        }
    }
    if (def_lang_off == 0) return null;
    return sc.sub(def_lang_off);
}

pub fn getLookupCount(layout: BinView) u16 {
    const ll_off = layout.readU16(8) orelse return 0;
    const ll = layout.sub(ll_off) orelse return 0;
    return ll.readU16(0) orelse 0;
}

pub fn getLookupView(layout: BinView, lookup_index: u16) ?BinView {
    const ll_off = layout.readU16(8) orelse return null;
    const ll = layout.sub(ll_off) orelse return null;
    const count = ll.readU16(0) orelse return null;
    if (lookup_index >= count) return null;
    const off = ll.readU16(2 + @as(usize, lookup_index) * 2) orelse return null;
    return ll.sub(off);
}
