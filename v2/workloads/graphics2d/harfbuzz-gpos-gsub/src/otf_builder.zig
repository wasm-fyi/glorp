const std = @import("std");
const otf = @import("otf_reader.zig");

pub const NUM_GLYPHS: u16 = 157;

pub inline fn asciiGid(ch: u8) u16 {
    return @as(u16, ch - 0x20) + 1;
}

// Combining marks (96..103)
pub const GID_COMB_GRAVE: u16 = 96; // U+0300
pub const GID_COMB_ACUTE: u16 = 97; // U+0301
pub const GID_COMB_CIRCUMFLEX: u16 = 98; // U+0302
pub const GID_COMB_TILDE: u16 = 99; // U+0303
pub const GID_COMB_DIAERESIS: u16 = 100; // U+0308
pub const GID_COMB_CARON: u16 = 101; // U+030C
pub const GID_COMB_DOTBELOW: u16 = 102; // U+0323
pub const GID_COMB_CEDILLA: u16 = 103; // U+0327

// Precomposed Latin (104..107) decomposed by ccmp
pub const GID_E_ACUTE: u16 = 104; // U+00E9
pub const GID_A_GRAVE: u16 = 105; // U+00E0
pub const GID_N_TILDE: u16 = 106; // U+00F1
pub const GID_C_CEDILLA: u16 = 107; // U+00E7

// Ligatures (108..122)
pub const GID_LIG_FFI: u16 = 108;
pub const GID_LIG_FFL: u16 = 109;
pub const GID_LIG_FF: u16 = 110;
pub const GID_LIG_FI: u16 = 111;
pub const GID_LIG_FL: u16 = 112;
pub const GID_LIG_CT: u16 = 113;
pub const GID_LIG_ST: u16 = 114;
pub const GID_LIG_TH: u16 = 115;
pub const GID_LIG_ARROW: u16 = 116; // ->
pub const GID_LIG_FAT_ARROW: u16 = 117; // =>
pub const GID_LIG_NEQ: u16 = 118; // !=
pub const GID_LIG_LEQ: u16 = 119; // <=
pub const GID_LIG_GEQ: u16 = 120; // >=
pub const GID_LIG_STRICT_EQ: u16 = 121; // ===
pub const GID_LIG_STRICT_NEQ: u16 = 122; // !==

// Small caps (123..148) for 'a'..'z' (delta = +57)
pub const GID_SC_BASE: u16 = 123;
pub const SMCP_DELTA: i16 = 57;

// Contextual / stylistic alternates (149..156)
pub const GID_F_SHORT: u16 = 149;
pub const GID_S_FINAL: u16 = 150;
pub const GID_A_ALT1: u16 = 151;
pub const GID_A_ALT2: u16 = 152;
pub const GID_G_ALT1: u16 = 153;
pub const GID_G_ALT2: u16 = 154;
pub const GID_Q_LONG: u16 = 155;
pub const GID_R_SWASH: u16 = 156;

const Buf = struct {
    allocator: std.mem.Allocator,
    bytes: std.ArrayListUnmanaged(u8) = .empty,

    fn pos(self: *const Buf) usize {
        return self.bytes.items.len;
    }

    fn writeU16(self: *Buf, v: u16) !void {
        var tmp: [2]u8 = undefined;
        std.mem.writeInt(u16, &tmp, v, .big);
        try self.bytes.appendSlice(self.allocator, &tmp);
    }

    fn writeI16(self: *Buf, v: i16) !void {
        var tmp: [2]u8 = undefined;
        std.mem.writeInt(i16, &tmp, v, .big);
        try self.bytes.appendSlice(self.allocator, &tmp);
    }

    fn writeU32(self: *Buf, v: u32) !void {
        var tmp: [4]u8 = undefined;
        std.mem.writeInt(u32, &tmp, v, .big);
        try self.bytes.appendSlice(self.allocator, &tmp);
    }

    fn patchU16(self: *Buf, at: usize, v: u16) void {
        std.mem.writeInt(u16, self.bytes.items[at..][0..2], v, .big);
    }

    fn patchU32(self: *Buf, at: usize, v: u32) void {
        std.mem.writeInt(u32, self.bytes.items[at..][0..4], v, .big);
    }

    fn pad4(self: *Buf) !void {
        while ((self.bytes.items.len & 3) != 0) {
            try self.bytes.append(self.allocator, 0);
        }
    }
};

fn writeCoverageFmt1(b: *Buf, glyphs: []const u16) !void {
    try b.writeU16(1);
    try b.writeU16(@intCast(glyphs.len));
    for (glyphs) |g| try b.writeU16(g);
}

fn writeCoverageFmt2(b: *Buf, ranges: []const [3]u16) !void {
    try b.writeU16(2);
    try b.writeU16(@intCast(ranges.len));
    for (ranges) |r| {
        try b.writeU16(r[0]);
        try b.writeU16(r[1]);
        try b.writeU16(r[2]);
    }
}

fn writeClassDefFmt2(b: *Buf, ranges: []const [3]u16) !void {
    try b.writeU16(2);
    try b.writeU16(@intCast(ranges.len));
    for (ranges) |r| {
        try b.writeU16(r[0]);
        try b.writeU16(r[1]);
        try b.writeU16(r[2]);
    }
}

fn buildCmapTable(allocator: std.mem.Allocator) ![]u8 {
    var b = Buf{ .allocator = allocator };
    // cmap header: version=0, numTables=1
    try b.writeU16(0);
    try b.writeU16(1);
    // EncodingRecord: platform=3 (Windows), encoding=1 (Unicode BMP), offset=12
    try b.writeU16(3);
    try b.writeU16(1);
    try b.writeU32(12);

    // Format 4 subtable with sorted BMP segments
    const Seg = struct { start: u16, end: u16, delta: i16 };
    const segs = [_]Seg{
        .{ .start = 0x0020, .end = 0x007E, .delta = @as(i16, 1) - 0x0020 }, // ASCII -> 1..95
        .{ .start = 0x00E0, .end = 0x00E0, .delta = @as(i16, GID_A_GRAVE) - 0x00E0 },
        .{ .start = 0x00E7, .end = 0x00E7, .delta = @as(i16, GID_C_CEDILLA) - 0x00E7 },
        .{ .start = 0x00E9, .end = 0x00E9, .delta = @as(i16, GID_E_ACUTE) - 0x00E9 },
        .{ .start = 0x00F1, .end = 0x00F1, .delta = @as(i16, GID_N_TILDE) - 0x00F1 },
        .{ .start = 0x0300, .end = 0x0303, .delta = @as(i16, GID_COMB_GRAVE) - 0x0300 },
        .{ .start = 0x0308, .end = 0x0308, .delta = @as(i16, GID_COMB_DIAERESIS) - 0x0308 },
        .{ .start = 0x030C, .end = 0x030C, .delta = @as(i16, GID_COMB_CARON) - 0x030C },
        .{ .start = 0x0323, .end = 0x0323, .delta = @as(i16, GID_COMB_DOTBELOW) - 0x0323 },
        .{ .start = 0x0327, .end = 0x0327, .delta = @as(i16, GID_COMB_CEDILLA) - 0x0327 },
        .{ .start = 0xFFFF, .end = 0xFFFF, .delta = 1 },
    };

    const seg_count: u16 = segs.len;
    const sub_start = b.pos();
    try b.writeU16(4); // format
    const len_patch = b.pos();
    try b.writeU16(0); // length
    try b.writeU16(0); // language
    try b.writeU16(seg_count * 2);
    try b.writeU16(16); // searchRange
    try b.writeU16(3); // entrySelector
    try b.writeU16(seg_count * 2 - 16); // rangeShift

    for (segs) |s| try b.writeU16(s.end);
    try b.writeU16(0); // reservedPad
    for (segs) |s| try b.writeU16(s.start);
    for (segs) |s| try b.writeI16(s.delta);
    for (segs) |_| try b.writeU16(0); // idRangeOffset = 0 (direct delta)

    b.patchU16(len_patch, @intCast(b.pos() - sub_start));
    return b.bytes.items;
}

fn buildHmtxTable(allocator: std.mem.Allocator) ![]u8 {
    var b = Buf{ .allocator = allocator };
    var gid: u16 = 0;
    while (gid < NUM_GLYPHS) : (gid += 1) {
        var adv: u16 = 560;
        var lsb: i16 = 35;
        if (gid == 0) {
            adv = 600;
            lsb = 50;
        } else if (gid >= 1 and gid <= 95) {
            const ch: u8 = @intCast(gid - 1 + 0x20);
            adv = switch (ch) {
                ' ' => 280,
                'i', 'l', '!', '|', '.', ',', ':', ';', '\'' => 270,
                'I', 'j', 'f', 't', 'r', '(', ')', '[', ']' => 360,
                'm', 'w', 'M', 'W' => 840,
                'A'...'H', 'J'...'L', 'N'...'V', 'X'...'Z' => 680,
                '0'...'9' => 560,
                else => 530,
            };
            lsb = switch (ch) {
                ' ' => 0,
                'A', 'V', 'W', 'Y', 'T' => 15,
                'j', 'f' => -20,
                else => 38,
            };
        } else if (gid >= GID_COMB_GRAVE and gid <= GID_COMB_CEDILLA) {
            adv = 0; // non-spacing combining marks
            lsb = -180;
        } else if (gid >= GID_LIG_FFI and gid <= GID_LIG_STRICT_NEQ) {
            adv = switch (gid) {
                GID_LIG_FFI, GID_LIG_FFL => 890,
                GID_LIG_STRICT_EQ, GID_LIG_STRICT_NEQ => 1320,
                GID_LIG_ARROW, GID_LIG_FAT_ARROW, GID_LIG_NEQ, GID_LIG_LEQ, GID_LIG_GEQ => 940,
                else => 650,
            };
            lsb = 25;
        } else if (gid >= GID_SC_BASE and gid < GID_SC_BASE + 26) {
            const idx = gid - GID_SC_BASE;
            adv = if (idx == ('i' - 'a')) 340 else if (idx == ('m' - 'a') or idx == ('w' - 'a')) 740 else 580;
            lsb = 30;
        } else {
            adv = 540;
            lsb = 20;
        }
        try b.writeU16(adv);
        try b.writeI16(lsb);
    }
    return b.bytes.items;
}

fn buildGdefTable(allocator: std.mem.Allocator) ![]u8 {
    var b = Buf{ .allocator = allocator };
    // GDEF v1.0 header (12 bytes)
    try b.writeU16(1); // majorVersion
    try b.writeU16(0); // minorVersion
    const glyph_cls_patch = b.pos();
    try b.writeU16(0); // glyphClassDefOffset
    try b.writeU16(0); // attachListOffset
    try b.writeU16(0); // ligCaretListOffset
    const mark_cls_patch = b.pos();
    try b.writeU16(0); // markAttachClassDefOffset

    b.patchU16(glyph_cls_patch, @intCast(b.pos()));
    try writeClassDefFmt2(&b, &.{
        .{ 1, 95, 1 }, // ASCII -> Base
        .{ GID_COMB_GRAVE, GID_COMB_CEDILLA, 3 }, // Combining marks -> Mark
        .{ GID_E_ACUTE, GID_C_CEDILLA, 1 }, // Precomposed -> Base
        .{ GID_LIG_FFI, GID_LIG_STRICT_NEQ, 2 }, // Ligatures -> Ligature
        .{ GID_SC_BASE, GID_R_SWASH, 1 }, // Small caps & alternates -> Base
    });

    b.patchU16(mark_cls_patch, @intCast(b.pos()));
    try writeClassDefFmt2(&b, &.{
        .{ GID_COMB_GRAVE, GID_COMB_CARON, 1 }, // Above marks = class 1
        .{ GID_COMB_DOTBELOW, GID_COMB_CEDILLA, 2 }, // Below marks = class 2
    });

    return b.bytes.items;
}

const FeatureSpec = struct {
    tag: otf.Tag,
    lookups: []const u16,
};

fn writeLayoutLists(
    b: *Buf,
    features: []const FeatureSpec,
    lookup_blobs: []const []const u8,
) !void {
    const table_start = b.pos();
    // Header: version 1.0 (4B), scriptListOffset (2B), featureListOffset (2B), lookupListOffset (2B)
    try b.writeU16(1);
    try b.writeU16(0);
    const sl_patch = b.pos();
    try b.writeU16(0);
    const fl_patch = b.pos();
    try b.writeU16(0);
    const ll_patch = b.pos();
    try b.writeU16(0);

    // ScriptList: DFLT and latn both point to a shared Script table with all features
    const sl_off = b.pos() - table_start;
    b.patchU16(sl_patch, @intCast(sl_off));
    const sl_start = b.pos();
    try b.writeU16(2); // scriptCount
    try b.writeU32(otf.TAG_DFLT);
    const sc1_patch = b.pos();
    try b.writeU16(0);
    try b.writeU32(otf.TAG_LATN);
    const sc2_patch = b.pos();
    try b.writeU16(0);

    const sc_rel: u16 = @intCast(b.pos() - sl_start);
    b.patchU16(sc1_patch, sc_rel);
    b.patchU16(sc2_patch, sc_rel);
    // Script table: defaultLangSysOffset=4, langSysCount=0
    try b.writeU16(4);
    try b.writeU16(0);
    // Default LangSys table
    try b.writeU16(0); // lookupOrderOffset
    try b.writeU16(0xFFFF); // requiredFeatureIndex (none)
    try b.writeU16(@intCast(features.len));
    for (0..features.len) |fi| try b.writeU16(@intCast(fi));

    // FeatureList
    const fl_off = b.pos() - table_start;
    b.patchU16(fl_patch, @intCast(fl_off));
    const fl_start = b.pos();
    try b.writeU16(@intCast(features.len));
    var feat_patches: [16]usize = undefined;
    for (features, 0..) |f, i| {
        try b.writeU32(f.tag);
        feat_patches[i] = b.pos();
        try b.writeU16(0);
    }
    for (features, 0..) |f, i| {
        b.patchU16(feat_patches[i], @intCast(b.pos() - fl_start));
        try b.writeU16(0); // featureParamsOffset
        try b.writeU16(@intCast(f.lookups.len));
        for (f.lookups) |li| try b.writeU16(li);
    }

    // LookupList
    const ll_off = b.pos() - table_start;
    b.patchU16(ll_patch, @intCast(ll_off));
    const ll_start = b.pos();
    try b.writeU16(@intCast(lookup_blobs.len));
    var l_patches: [32]usize = undefined;
    for (0..lookup_blobs.len) |i| {
        l_patches[i] = b.pos();
        try b.writeU16(0);
    }
    for (lookup_blobs, 0..) |blob, i| {
        b.patchU16(l_patches[i], @intCast(b.pos() - ll_start));
        try b.bytes.appendSlice(b.allocator, blob);
    }
}

fn wrapLookup(allocator: std.mem.Allocator, lookup_type: u16, flag: otf.LookupFlag, subtables: []const []const u8) ![]u8 {
    var b = Buf{ .allocator = allocator };
    try b.writeU16(lookup_type);
    try b.writeU16(@bitCast(flag));
    try b.writeU16(@intCast(subtables.len));
    var patches: [8]usize = undefined;
    for (0..subtables.len) |i| {
        patches[i] = b.pos();
        try b.writeU16(0);
    }
    for (subtables, 0..) |st, i| {
        b.patchU16(patches[i], @intCast(b.pos()));
        try b.bytes.appendSlice(b.allocator, st);
    }
    return b.bytes.items;
}

fn buildGsubSingleFmt1(allocator: std.mem.Allocator, start_gid: u16, end_gid: u16, delta: i16) ![]u8 {
    var b = Buf{ .allocator = allocator };
    try b.writeU16(1); // format 1
    try b.writeU16(6); // coverageOffset
    try b.writeI16(delta);
    try writeCoverageFmt2(&b, &.{.{ start_gid, end_gid, 0 }});
    return b.bytes.items;
}

fn buildGsubSingleFmt2(allocator: std.mem.Allocator, from_glyphs: []const u16, to_glyphs: []const u16) ![]u8 {
    var b = Buf{ .allocator = allocator };
    try b.writeU16(2); // format 2
    const cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(@intCast(to_glyphs.len));
    for (to_glyphs) |g| try b.writeU16(g);
    b.patchU16(cov_patch, @intCast(b.pos()));
    try writeCoverageFmt1(&b, from_glyphs);
    return b.bytes.items;
}

fn buildGsubMultipleFmt1(allocator: std.mem.Allocator, inputs: []const u16, seqs: []const []const u16) ![]u8 {
    var b = Buf{ .allocator = allocator };
    try b.writeU16(1); // format 1
    const cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(@intCast(seqs.len));
    var seq_patches: [16]usize = undefined;
    for (0..seqs.len) |i| {
        seq_patches[i] = b.pos();
        try b.writeU16(0);
    }
    for (seqs, 0..) |seq, i| {
        b.patchU16(seq_patches[i], @intCast(b.pos()));
        try b.writeU16(@intCast(seq.len));
        for (seq) |g| try b.writeU16(g);
    }
    b.patchU16(cov_patch, @intCast(b.pos()));
    try writeCoverageFmt1(&b, inputs);
    return b.bytes.items;
}

fn buildGsubAlternateFmt1(allocator: std.mem.Allocator, inputs: []const u16, alt_sets: []const []const u16) ![]u8 {
    var b = Buf{ .allocator = allocator };
    try b.writeU16(1);
    const cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(@intCast(alt_sets.len));
    var patches: [16]usize = undefined;
    for (0..alt_sets.len) |i| {
        patches[i] = b.pos();
        try b.writeU16(0);
    }
    for (alt_sets, 0..) |alts, i| {
        b.patchU16(patches[i], @intCast(b.pos()));
        try b.writeU16(@intCast(alts.len));
        for (alts) |g| try b.writeU16(g);
    }
    b.patchU16(cov_patch, @intCast(b.pos()));
    try writeCoverageFmt1(&b, inputs);
    return b.bytes.items;
}

const LigEntry = struct {
    lig_glyph: u16,
    components: []const u16, // remaining components after first glyph
};

const LigSetSpec = struct {
    first_glyph: u16,
    ligs: []const LigEntry,
};

fn buildGsubLigatureFmt1(allocator: std.mem.Allocator, sets: []const LigSetSpec) ![]u8 {
    var b = Buf{ .allocator = allocator };
    try b.writeU16(1);
    const cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(@intCast(sets.len));
    var set_patches: [16]usize = undefined;
    for (0..sets.len) |i| {
        set_patches[i] = b.pos();
        try b.writeU16(0);
    }

    var firsts: [16]u16 = undefined;
    for (sets, 0..) |set, i| {
        firsts[i] = set.first_glyph;
        const set_start = b.pos();
        b.patchU16(set_patches[i], @intCast(set_start));
        try b.writeU16(@intCast(set.ligs.len));
        var lig_patches: [16]usize = undefined;
        for (0..set.ligs.len) |j| {
            lig_patches[j] = b.pos();
            try b.writeU16(0);
        }
        for (set.ligs, 0..) |lig, j| {
            b.patchU16(lig_patches[j], @intCast(b.pos() - set_start));
            try b.writeU16(lig.lig_glyph);
            try b.writeU16(@intCast(lig.components.len + 1));
            for (lig.components) |c| try b.writeU16(c);
        }
    }

    b.patchU16(cov_patch, @intCast(b.pos()));
    try writeCoverageFmt1(&b, firsts[0..sets.len]);
    return b.bytes.items;
}

const SeqLookupRec = struct {
    seq_index: u16,
    lookup_index: u16,
};

fn buildGsubChainContextFmt3(
    allocator: std.mem.Allocator,
    backtrack_covs: []const []const u16,
    input_covs: []const []const u16,
    lookahead_covs: []const []const u16,
    seq_lookups: []const SeqLookupRec,
) ![]u8 {
    var b = Buf{ .allocator = allocator };
    try b.writeU16(3); // Format 3 (Coverage-based chaining context)
    try b.writeU16(@intCast(backtrack_covs.len));
    var bt_patches: [8]usize = undefined;
    for (0..backtrack_covs.len) |i| {
        bt_patches[i] = b.pos();
        try b.writeU16(0);
    }
    try b.writeU16(@intCast(input_covs.len));
    var in_patches: [8]usize = undefined;
    for (0..input_covs.len) |i| {
        in_patches[i] = b.pos();
        try b.writeU16(0);
    }
    try b.writeU16(@intCast(lookahead_covs.len));
    var la_patches: [8]usize = undefined;
    for (0..lookahead_covs.len) |i| {
        la_patches[i] = b.pos();
        try b.writeU16(0);
    }
    try b.writeU16(@intCast(seq_lookups.len));
    for (seq_lookups) |r| {
        try b.writeU16(r.seq_index);
        try b.writeU16(r.lookup_index);
    }

    for (backtrack_covs, 0..) |cov, i| {
        b.patchU16(bt_patches[i], @intCast(b.pos()));
        try writeCoverageFmt1(&b, cov);
    }
    for (input_covs, 0..) |cov, i| {
        b.patchU16(in_patches[i], @intCast(b.pos()));
        try writeCoverageFmt1(&b, cov);
    }
    for (lookahead_covs, 0..) |cov, i| {
        b.patchU16(la_patches[i], @intCast(b.pos()));
        try writeCoverageFmt1(&b, cov);
    }
    return b.bytes.items;
}

fn buildGsubTable(allocator: std.mem.Allocator) ![]u8 {
    // Lookup 0 (ccmp): Type 2 Multiple Substitution (precomposed -> base + combining mark)
    const seq_e_acute = [_]u16{ asciiGid('e'), GID_COMB_ACUTE };
    const seq_a_grave = [_]u16{ asciiGid('a'), GID_COMB_GRAVE };
    const seq_n_tilde = [_]u16{ asciiGid('n'), GID_COMB_TILDE };
    const seq_c_ced = [_]u16{ asciiGid('c'), GID_COMB_CEDILLA };
    const l0_sub = try buildGsubMultipleFmt1(
        allocator,
        &.{ GID_E_ACUTE, GID_A_GRAVE, GID_N_TILDE, GID_C_CEDILLA },
        &.{ &seq_e_acute, &seq_a_grave, &seq_n_tilde, &seq_c_ced },
    );
    const l0 = try wrapLookup(allocator, 2, .{}, &.{l0_sub});

    // Lookup 1 (liga): Type 4 Ligature Substitution (ffi, ffl, ff, fi, fl) with IgnoreMarks
    const c_fi = [_]u16{ asciiGid('f'), asciiGid('i') };
    const c_fl = [_]u16{ asciiGid('f'), asciiGid('l') };
    const c_f = [_]u16{asciiGid('f')};
    const c_i = [_]u16{asciiGid('i')};
    const c_l = [_]u16{asciiGid('l')};
    const l1_sub = try buildGsubLigatureFmt1(allocator, &.{
        .{
            .first_glyph = asciiGid('f'),
            .ligs = &.{
                .{ .lig_glyph = GID_LIG_FFI, .components = &c_fi },
                .{ .lig_glyph = GID_LIG_FFL, .components = &c_fl },
                .{ .lig_glyph = GID_LIG_FF, .components = &c_f },
                .{ .lig_glyph = GID_LIG_FI, .components = &c_i },
                .{ .lig_glyph = GID_LIG_FL, .components = &c_l },
            },
        },
    });
    const l1 = try wrapLookup(allocator, 4, .{ .ignore_marks = true }, &.{l1_sub});

    // Lookup 2 (dlig): Type 4 Discretionary Ligatures (Th, ct, st)
    const c_h = [_]u16{asciiGid('h')};
    const c_t = [_]u16{asciiGid('t')};
    const l2_sub = try buildGsubLigatureFmt1(allocator, &.{
        .{
            .first_glyph = asciiGid('T'),
            .ligs = &.{.{ .lig_glyph = GID_LIG_TH, .components = &c_h }},
        },
        .{
            .first_glyph = asciiGid('c'),
            .ligs = &.{.{ .lig_glyph = GID_LIG_CT, .components = &c_t }},
        },
        .{
            .first_glyph = asciiGid('s'),
            .ligs = &.{.{ .lig_glyph = GID_LIG_ST, .components = &c_t }},
        },
    });
    const l2 = try wrapLookup(allocator, 4, .{ .ignore_marks = true }, &.{l2_sub});

    // Lookup 3 (clig): Type 4 Programming / Contextual Ligatures (!==, !=, ->, <=, ===, =>, >=)
    const c_eq_eq = [_]u16{ asciiGid('='), asciiGid('=') };
    const c_eq = [_]u16{asciiGid('=')};
    const c_gt = [_]u16{asciiGid('>')};
    const l3_sub = try buildGsubLigatureFmt1(allocator, &.{
        .{
            .first_glyph = asciiGid('!'),
            .ligs = &.{
                .{ .lig_glyph = GID_LIG_STRICT_NEQ, .components = &c_eq_eq },
                .{ .lig_glyph = GID_LIG_NEQ, .components = &c_eq },
            },
        },
        .{
            .first_glyph = asciiGid('-'),
            .ligs = &.{.{ .lig_glyph = GID_LIG_ARROW, .components = &c_gt }},
        },
        .{
            .first_glyph = asciiGid('<'),
            .ligs = &.{.{ .lig_glyph = GID_LIG_LEQ, .components = &c_eq }},
        },
        .{
            .first_glyph = asciiGid('='),
            .ligs = &.{
                .{ .lig_glyph = GID_LIG_STRICT_EQ, .components = &c_eq_eq },
                .{ .lig_glyph = GID_LIG_FAT_ARROW, .components = &c_gt },
            },
        },
        .{
            .first_glyph = asciiGid('>'),
            .ligs = &.{.{ .lig_glyph = GID_LIG_GEQ, .components = &c_eq }},
        },
    });
    const l3 = try wrapLookup(allocator, 4, .{}, &.{l3_sub});

    // Lookup 4 (smcp): Type 1 Format 1 Single Substitution ('a'..'z' -> small caps)
    const l4_sub = try buildGsubSingleFmt1(allocator, asciiGid('a'), asciiGid('z'), SMCP_DELTA);
    const l4 = try wrapLookup(allocator, 1, .{}, &.{l4_sub});

    // Lookup 5 (salt): Type 3 Alternate Substitution (a, g, R)
    const alts_R = [_]u16{GID_R_SWASH};
    const alts_a = [_]u16{ GID_A_ALT1, GID_A_ALT2 };
    const alts_g = [_]u16{ GID_G_ALT1, GID_G_ALT2 };
    const l5_sub = try buildGsubAlternateFmt1(
        allocator,
        &.{ asciiGid('R'), asciiGid('a'), asciiGid('g') },
        &.{ &alts_R, &alts_a, &alts_g },
    );
    const l5 = try wrapLookup(allocator, 3, .{}, &.{l5_sub});

    // Lookup 6 (nested helper for calt): Type 1 Format 2 Single Substitution
    // Maps: Q -> Q.long, a -> a.alt1, f -> f.short, s -> s.final
    const l6_sub = try buildGsubSingleFmt2(
        allocator,
        &.{ asciiGid('Q'), asciiGid('a'), asciiGid('f'), asciiGid('s') },
        &.{ GID_Q_LONG, GID_A_ALT1, GID_F_SHORT, GID_S_FINAL },
    );
    const l6 = try wrapLookup(allocator, 1, .{}, &.{l6_sub});

    // Lookup 7 (calt): Type 6 Format 3 Chaining Contextual Substitution (4 subtables invoking Lookup 6):
    //   Subtable 0: 'f' before tall letters / parens / question / excl / combining marks -> f.short
    const l7_st0 = try buildGsubChainContextFmt3(
        allocator,
        &.{},
        &.{&.{asciiGid('f')}},
        &.{&.{ asciiGid('!'), asciiGid(')'), asciiGid('?'), asciiGid('b'), asciiGid('d'), asciiGid('h'), asciiGid('k'), asciiGid('t'), GID_COMB_GRAVE, GID_COMB_ACUTE, GID_COMB_CIRCUMFLEX, GID_COMB_DIAERESIS }},
        &.{.{ .seq_index = 0, .lookup_index = 6 }},
    );
    //   Subtable 1: 's' at word end (followed by space, comma, period, semicolon, colon, ')', '?', '!') -> s.final
    const l7_st1 = try buildGsubChainContextFmt3(
        allocator,
        &.{&.{ asciiGid('a'), asciiGid('e'), asciiGid('i'), asciiGid('o'), asciiGid('u'), asciiGid('n'), asciiGid('r'), asciiGid('t') }},
        &.{&.{asciiGid('s')}},
        &.{&.{ asciiGid(' '), asciiGid('!'), asciiGid(')'), asciiGid(','), asciiGid('.'), asciiGid(':'), asciiGid(';'), asciiGid('?') }},
        &.{.{ .seq_index = 0, .lookup_index = 6 }},
    );
    //   Subtable 2: 'Q' followed by 'u' -> Q.long
    const l7_st2 = try buildGsubChainContextFmt3(
        allocator,
        &.{},
        &.{&.{asciiGid('Q')}},
        &.{&.{asciiGid('u')}},
        &.{.{ .seq_index = 0, .lookup_index = 6 }},
    );
    //   Subtable 3: 'a' preceded by 'g' or 'q' -> a.alt1
    const l7_st3 = try buildGsubChainContextFmt3(
        allocator,
        &.{&.{ asciiGid('g'), asciiGid('q') }},
        &.{&.{asciiGid('a')}},
        &.{},
        &.{.{ .seq_index = 0, .lookup_index = 6 }},
    );
    const l7 = try wrapLookup(allocator, 6, .{}, &.{ l7_st0, l7_st1, l7_st2, l7_st3 });

    const features = [_]FeatureSpec{
        .{ .tag = otf.TAG_CALT, .lookups = &.{7} },
        .{ .tag = otf.TAG_CCMP, .lookups = &.{0} },
        .{ .tag = otf.TAG_CLIG, .lookups = &.{3} },
        .{ .tag = otf.TAG_DLIG, .lookups = &.{2} },
        .{ .tag = otf.TAG_LIGA, .lookups = &.{1} },
        .{ .tag = otf.TAG_SALT, .lookups = &.{5} },
        .{ .tag = otf.TAG_SMCP, .lookups = &.{4} },
    };

    var b = Buf{ .allocator = allocator };
    try writeLayoutLists(&b, &features, &.{ l0, l1, l2, l3, l4, l5, l6, l7 });
    return b.bytes.items;
}

fn buildGposSingleFmt1(allocator: std.mem.Allocator, glyphs: []const u16, x_place: i16, x_adv: i16) ![]u8 {
    var b = Buf{ .allocator = allocator };
    const vf = otf.ValueFormat{ .x_placement = true, .x_advance = true };
    try b.writeU16(1); // format 1
    try b.writeU16(10); // coverageOffset (header=10 bytes)
    try b.writeU16(@bitCast(vf));
    try b.writeI16(x_place);
    try b.writeI16(x_adv);
    try writeCoverageFmt1(&b, glyphs);
    return b.bytes.items;
}

const KernPair = struct { second: u16, x_adv1: i16 };
const KernSet = struct { first: u16, pairs: []const KernPair };

fn buildGposPairFmt1(allocator: std.mem.Allocator, sets: []const KernSet) ![]u8 {
    var b = Buf{ .allocator = allocator };
    const vf1 = otf.ValueFormat{ .x_advance = true };
    const vf2 = otf.ValueFormat{};
    try b.writeU16(1); // format 1
    const cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(@bitCast(vf1));
    try b.writeU16(@bitCast(vf2));
    try b.writeU16(@intCast(sets.len));

    var patches: [24]usize = undefined;
    for (0..sets.len) |i| {
        patches[i] = b.pos();
        try b.writeU16(0);
    }

    var firsts: [24]u16 = undefined;
    for (sets, 0..) |s, i| {
        firsts[i] = s.first;
        b.patchU16(patches[i], @intCast(b.pos()));
        try b.writeU16(@intCast(s.pairs.len));
        for (s.pairs) |p| {
            try b.writeU16(p.second);
            try b.writeI16(p.x_adv1);
        }
    }

    b.patchU16(cov_patch, @intCast(b.pos()));
    try writeCoverageFmt1(&b, firsts[0..sets.len]);
    return b.bytes.items;
}

fn buildGposPairFmt2(allocator: std.mem.Allocator) ![]u8 {
    // Class-based kerning matrix (6 x 6 classes covering uppercase/lowercase/punctuation/small-caps)
    // Class 1: A, L, K, R, X
    // Class 2: T, V, W, Y, F, P
    // Class 3: O, C, G, Q, D
    // Class 4: a, c, d, e, g, o, q
    // Class 5: ., , : ; ! ?
    var b = Buf{ .allocator = allocator };
    const vf1 = otf.ValueFormat{ .x_advance = true };
    const vf2 = otf.ValueFormat{ .x_placement = true };
    const class1_count: u16 = 6;
    const class2_count: u16 = 6;

    try b.writeU16(2); // format 2
    const cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(@bitCast(vf1));
    try b.writeU16(@bitCast(vf2));
    const cd1_patch = b.pos();
    try b.writeU16(0);
    const cd2_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(class1_count);
    try b.writeU16(class2_count);

    const matrix = [6][6][2]i16{
        // c2:    0         1          2          3          4          5
        .{ .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 } },
        .{ .{ 0, 0 }, .{ 0, 0 }, .{ -55, 0 }, .{ -25, 0 }, .{ -18, 0 }, .{ -12, 0 } }, // c1=1 (A,L,K,R)
        .{ .{ 0, 0 }, .{ -62, 0 }, .{ 8, 4 }, .{ -34, 0 }, .{ -48, -6 }, .{ -70, 0 } }, // c1=2 (T,V,W,Y,F,P)
        .{ .{ 0, 0 }, .{ -22, 0 }, .{ -30, 0 }, .{ -10, 0 }, .{ -14, 0 }, .{ -28, 0 } }, // c1=3 (O,C,G,Q,D)
        .{ .{ 0, 0 }, .{ -15, 0 }, .{ -38, 0 }, .{ -12, 0 }, .{ -6, 0 }, .{ -18, 0 } }, // c1=4 (a,c,d,e,g,o,q)
        .{ .{ 0, 0 }, .{ 0, 0 }, .{ -20, 0 }, .{ -16, 0 }, .{ 0, 0 }, .{ 0, 0 } }, // c1=5 (punct)
    };
    for (0..class1_count) |c1| {
        for (0..class2_count) |c2| {
            try b.writeI16(matrix[c1][c2][0]); // vf1.x_advance
            try b.writeI16(matrix[c1][c2][1]); // vf2.x_placement
        }
    }

    b.patchU16(cov_patch, @intCast(b.pos()));
    try writeCoverageFmt2(&b, &.{.{ 1, 95, 0 }});

    // Sorted disjoint ClassDef ranges for both ClassDef1 and ClassDef2
    const class_ranges = [_][3]u16{
        .{ asciiGid('!'), asciiGid('!'), 5 },
        .{ asciiGid(','), asciiGid(','), 5 },
        .{ asciiGid('.'), asciiGid('.'), 5 },
        .{ asciiGid(':'), asciiGid(';'), 5 },
        .{ asciiGid('?'), asciiGid('?'), 5 },
        .{ asciiGid('A'), asciiGid('A'), 1 },
        .{ asciiGid('C'), asciiGid('D'), 3 },
        .{ asciiGid('F'), asciiGid('F'), 2 },
        .{ asciiGid('G'), asciiGid('G'), 3 },
        .{ asciiGid('K'), asciiGid('L'), 1 },
        .{ asciiGid('O'), asciiGid('O'), 3 },
        .{ asciiGid('P'), asciiGid('P'), 2 },
        .{ asciiGid('Q'), asciiGid('Q'), 3 },
        .{ asciiGid('R'), asciiGid('R'), 1 },
        .{ asciiGid('T'), asciiGid('T'), 2 },
        .{ asciiGid('V'), asciiGid('W'), 2 },
        .{ asciiGid('X'), asciiGid('X'), 1 },
        .{ asciiGid('Y'), asciiGid('Y'), 2 },
        .{ asciiGid('a'), asciiGid('a'), 4 },
        .{ asciiGid('c'), asciiGid('e'), 4 },
        .{ asciiGid('g'), asciiGid('g'), 4 },
        .{ asciiGid('o'), asciiGid('o'), 4 },
        .{ asciiGid('q'), asciiGid('q'), 4 },
    };

    b.patchU16(cd1_patch, @intCast(b.pos()));
    try writeClassDefFmt2(&b, &class_ranges);

    b.patchU16(cd2_patch, @intCast(b.pos()));
    try writeClassDefFmt2(&b, &class_ranges);

    return b.bytes.items;
}

fn writeAnchorFmt1(b: *Buf, x: i16, y: i16) !void {
    try b.writeU16(1);
    try b.writeI16(x);
    try b.writeI16(y);
}

fn buildGposMarkToBaseFmt1(allocator: std.mem.Allocator) ![]u8 {
    // 2 mark classes: class 0 = above marks (96..101), class 1 = below marks (102..103)
    // Bases: 'A'..'Z' (34..59) and 'a'..'z' (66..91) and small caps (123..148)
    var b = Buf{ .allocator = allocator };
    const mark_class_count: u16 = 2;

    try b.writeU16(1); // format 1
    const mark_cov_patch = b.pos();
    try b.writeU16(0);
    const base_cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(mark_class_count);
    const mark_arr_patch = b.pos();
    try b.writeU16(0);
    const base_arr_patch = b.pos();
    try b.writeU16(0);

    // MarkCoverage: 96..103 (8 marks)
    b.patchU16(mark_cov_patch, @intCast(b.pos()));
    try writeCoverageFmt2(&b, &.{.{ GID_COMB_GRAVE, GID_COMB_CEDILLA, 0 }});

    // BaseCoverage: A..Z (0..25), a..z (26..51), a.sc..z.sc (52..77)
    b.patchU16(base_cov_patch, @intCast(b.pos()));
    try writeCoverageFmt2(&b, &.{
        .{ asciiGid('A'), asciiGid('Z'), 0 },
        .{ asciiGid('a'), asciiGid('z'), 26 },
        .{ GID_SC_BASE, GID_SC_BASE + 25, 52 },
    });

    // MarkArray
    const ma_start = b.pos();
    b.patchU16(mark_arr_patch, @intCast(ma_start));
    try b.writeU16(8);
    var m_anchor_patches: [8]usize = undefined;
    const m_classes = [8]u16{ 0, 0, 0, 0, 0, 0, 1, 1 };
    const m_coords = [8][2]i16{
        .{ 0, 520 }, // grave
        .{ 0, 520 }, // acute
        .{ 0, 520 }, // circumflex
        .{ 0, 525 }, // tilde
        .{ 0, 525 }, // diaeresis
        .{ 0, 520 }, // caron
        .{ 0, -40 }, // dotbelow
        .{ 0, -35 }, // cedilla
    };
    for (0..8) |i| {
        try b.writeU16(m_classes[i]);
        m_anchor_patches[i] = b.pos();
        try b.writeU16(0);
    }
    for (0..8) |i| {
        b.patchU16(m_anchor_patches[i], @intCast(b.pos() - ma_start));
        try writeAnchorFmt1(&b, m_coords[i][0], m_coords[i][1]);
    }

    // BaseArray (78 bases x 2 mark classes = 156 anchor offsets)
    const ba_start = b.pos();
    b.patchU16(base_arr_patch, @intCast(ba_start));
    const base_count: usize = 78;
    try b.writeU16(@intCast(base_count));
    var ba_patches: [78][2]usize = undefined;
    for (0..base_count) |i| {
        ba_patches[i][0] = b.pos();
        try b.writeU16(0);
        ba_patches[i][1] = b.pos();
        try b.writeU16(0);
    }
    for (0..base_count) |i| {
        const is_upper = i < 26;
        const is_lower = i >= 26 and i < 52;
        const letter_idx: i16 = @intCast(i % 26);
        const top_x: i16 = if (is_upper) 330 + @rem(letter_idx, 5) * 8 else if (is_lower) 260 + @rem(letter_idx, 5) * 6 else 290;
        const top_y: i16 = if (is_upper) 720 else if (is_lower) 540 else 610;
        const bot_x: i16 = top_x - 10;
        const bot_y: i16 = -25;

        b.patchU16(ba_patches[i][0], @intCast(b.pos() - ba_start));
        try writeAnchorFmt1(&b, top_x, top_y);
        b.patchU16(ba_patches[i][1], @intCast(b.pos() - ba_start));
        try writeAnchorFmt1(&b, bot_x, bot_y);
    }
    return b.bytes.items;
}

fn buildGposMarkToLigFmt1(allocator: std.mem.Allocator) ![]u8 {
    // Attach above/below marks onto components of ffi, ffl, ff, fi, fl ligatures
    var b = Buf{ .allocator = allocator };
    const mark_class_count: u16 = 2;

    try b.writeU16(1);
    const mark_cov_patch = b.pos();
    try b.writeU16(0);
    const lig_cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(mark_class_count);
    const mark_arr_patch = b.pos();
    try b.writeU16(0);
    const lig_arr_patch = b.pos();
    try b.writeU16(0);

    b.patchU16(mark_cov_patch, @intCast(b.pos()));
    try writeCoverageFmt2(&b, &.{.{ GID_COMB_GRAVE, GID_COMB_CEDILLA, 0 }});

    b.patchU16(lig_cov_patch, @intCast(b.pos()));
    try writeCoverageFmt2(&b, &.{.{ GID_LIG_FFI, GID_LIG_FL, 0 }}); // 5 ligatures

    const ma_start = b.pos();
    b.patchU16(mark_arr_patch, @intCast(ma_start));
    try b.writeU16(8);
    var m_patches: [8]usize = undefined;
    for (0..8) |i| {
        try b.writeU16(if (i < 6) 0 else 1);
        m_patches[i] = b.pos();
        try b.writeU16(0);
    }
    for (0..8) |i| {
        b.patchU16(m_patches[i], @intCast(b.pos() - ma_start));
        try writeAnchorFmt1(&b, 0, if (i < 6) 520 else -40);
    }

    // LigatureArray (5 ligatures: ffi(3), ffl(3), ff(2), fi(2), fl(2))
    const la_start = b.pos();
    b.patchU16(lig_arr_patch, @intCast(la_start));
    const comp_counts = [5]u16{ 3, 3, 2, 2, 2 };
    try b.writeU16(5);
    var la_patches: [5]usize = undefined;
    for (0..5) |i| {
        la_patches[i] = b.pos();
        try b.writeU16(0);
    }
    for (0..5) |i| {
        const lt_start = b.pos();
        b.patchU16(la_patches[i], @intCast(lt_start - la_start));
        const cc = comp_counts[i];
        try b.writeU16(cc);
        var c_patches: [3][2]usize = undefined;
        for (0..cc) |c| {
            c_patches[c][0] = b.pos();
            try b.writeU16(0);
            c_patches[c][1] = b.pos();
            try b.writeU16(0);
        }
        for (0..cc) |c| {
            const cx: i16 = 170 + @as(i16, @intCast(c)) * 260;
            b.patchU16(c_patches[c][0], @intCast(b.pos() - lt_start));
            try writeAnchorFmt1(&b, cx, 710);
            b.patchU16(c_patches[c][1], @intCast(b.pos() - lt_start));
            try writeAnchorFmt1(&b, cx, -30);
        }
    }
    return b.bytes.items;
}

fn buildGposMarkToMarkFmt1(allocator: std.mem.Allocator) ![]u8 {
    // Stack above marks vertically (Mark1 attaches above Mark2)
    var b = Buf{ .allocator = allocator };
    const mark_class_count: u16 = 1;

    try b.writeU16(1);
    const m1_cov_patch = b.pos();
    try b.writeU16(0);
    const m2_cov_patch = b.pos();
    try b.writeU16(0);
    try b.writeU16(mark_class_count);
    const m1_arr_patch = b.pos();
    try b.writeU16(0);
    const m2_arr_patch = b.pos();
    try b.writeU16(0);

    b.patchU16(m1_cov_patch, @intCast(b.pos()));
    try writeCoverageFmt2(&b, &.{.{ GID_COMB_GRAVE, GID_COMB_CARON, 0 }}); // 6 above marks

    b.patchU16(m2_cov_patch, @intCast(b.pos()));
    try writeCoverageFmt2(&b, &.{.{ GID_COMB_GRAVE, GID_COMB_CARON, 0 }});

    const m1_start = b.pos();
    b.patchU16(m1_arr_patch, @intCast(m1_start));
    try b.writeU16(6);
    var p1: [6]usize = undefined;
    for (0..6) |i| {
        try b.writeU16(0);
        p1[i] = b.pos();
        try b.writeU16(0);
    }
    for (0..6) |i| {
        b.patchU16(p1[i], @intCast(b.pos() - m1_start));
        try writeAnchorFmt1(&b, 0, 515);
    }

    const m2_start = b.pos();
    b.patchU16(m2_arr_patch, @intCast(m2_start));
    try b.writeU16(6);
    var p2: [6]usize = undefined;
    for (0..6) |i| {
        p2[i] = b.pos();
        try b.writeU16(0);
    }
    for (0..6) |i| {
        b.patchU16(p2[i], @intCast(b.pos() - m2_start));
        try writeAnchorFmt1(&b, 12, 705 + @as(i16, @intCast(i)) * 8);
    }
    return b.bytes.items;
}

fn buildGposTable(allocator: std.mem.Allocator) ![]u8 {
    // Lookup 0 (kern): Type 2 Pair Positioning with BOTH Format 1 (explicit pairs) and Format 2 (class matrix)
    const p_A = [_]KernPair{
        .{ .second = asciiGid('T'), .x_adv1 = -68 },
        .{ .second = asciiGid('V'), .x_adv1 = -92 },
        .{ .second = asciiGid('W'), .x_adv1 = -78 },
        .{ .second = asciiGid('Y'), .x_adv1 = -86 },
        .{ .second = asciiGid('v'), .x_adv1 = -34 },
        .{ .second = asciiGid('w'), .x_adv1 = -28 },
        .{ .second = asciiGid('y'), .x_adv1 = -32 },
    };
    const p_F = [_]KernPair{
        .{ .second = asciiGid(','), .x_adv1 = -95 },
        .{ .second = asciiGid('.'), .x_adv1 = -95 },
        .{ .second = asciiGid('A'), .x_adv1 = -72 },
        .{ .second = asciiGid('a'), .x_adv1 = -44 },
        .{ .second = asciiGid('e'), .x_adv1 = -40 },
        .{ .second = asciiGid('o'), .x_adv1 = -42 },
    };
    const p_L = [_]KernPair{
        .{ .second = asciiGid('T'), .x_adv1 = -82 },
        .{ .second = asciiGid('V'), .x_adv1 = -88 },
        .{ .second = asciiGid('W'), .x_adv1 = -74 },
        .{ .second = asciiGid('Y'), .x_adv1 = -96 },
        .{ .second = asciiGid('y'), .x_adv1 = -38 },
    };
    const p_P = [_]KernPair{
        .{ .second = asciiGid(','), .x_adv1 = -110 },
        .{ .second = asciiGid('.'), .x_adv1 = -110 },
        .{ .second = asciiGid('A'), .x_adv1 = -84 },
        .{ .second = asciiGid('a'), .x_adv1 = -26 },
        .{ .second = asciiGid('e'), .x_adv1 = -22 },
        .{ .second = asciiGid('o'), .x_adv1 = -24 },
    };
    const p_T = [_]KernPair{
        .{ .second = asciiGid(','), .x_adv1 = -88 },
        .{ .second = asciiGid('.'), .x_adv1 = -88 },
        .{ .second = asciiGid('A'), .x_adv1 = -66 },
        .{ .second = asciiGid('a'), .x_adv1 = -74 },
        .{ .second = asciiGid('e'), .x_adv1 = -76 },
        .{ .second = asciiGid('o'), .x_adv1 = -78 },
        .{ .second = asciiGid('r'), .x_adv1 = -62 },
        .{ .second = asciiGid('u'), .x_adv1 = -58 },
        .{ .second = asciiGid('y'), .x_adv1 = -52 },
    };
    const p_V = [_]KernPair{
        .{ .second = asciiGid(','), .x_adv1 = -104 },
        .{ .second = asciiGid('.'), .x_adv1 = -104 },
        .{ .second = asciiGid('A'), .x_adv1 = -90 },
        .{ .second = asciiGid('a'), .x_adv1 = -68 },
        .{ .second = asciiGid('e'), .x_adv1 = -64 },
        .{ .second = asciiGid('o'), .x_adv1 = -66 },
    };
    const p_W = [_]KernPair{
        .{ .second = asciiGid(','), .x_adv1 = -86 },
        .{ .second = asciiGid('.'), .x_adv1 = -86 },
        .{ .second = asciiGid('A'), .x_adv1 = -76 },
        .{ .second = asciiGid('a'), .x_adv1 = -54 },
        .{ .second = asciiGid('e'), .x_adv1 = -50 },
        .{ .second = asciiGid('o'), .x_adv1 = -52 },
    };
    const p_Y = [_]KernPair{
        .{ .second = asciiGid(','), .x_adv1 = -112 },
        .{ .second = asciiGid('.'), .x_adv1 = -112 },
        .{ .second = asciiGid('A'), .x_adv1 = -86 },
        .{ .second = asciiGid('a'), .x_adv1 = -78 },
        .{ .second = asciiGid('e'), .x_adv1 = -76 },
        .{ .second = asciiGid('o'), .x_adv1 = -80 },
    };
    const p_f = [_]KernPair{
        .{ .second = asciiGid('!'), .x_adv1 = 42 },
        .{ .second = asciiGid(')'), .x_adv1 = 56 },
        .{ .second = asciiGid('?'), .x_adv1 = 48 },
    };
    const p_Qlong = [_]KernPair{
        .{ .second = asciiGid('u'), .x_adv1 = -32 },
    };

    const l0_st0 = try buildGposPairFmt1(allocator, &.{
        .{ .first = asciiGid('A'), .pairs = &p_A },
        .{ .first = asciiGid('F'), .pairs = &p_F },
        .{ .first = asciiGid('L'), .pairs = &p_L },
        .{ .first = asciiGid('P'), .pairs = &p_P },
        .{ .first = asciiGid('T'), .pairs = &p_T },
        .{ .first = asciiGid('V'), .pairs = &p_V },
        .{ .first = asciiGid('W'), .pairs = &p_W },
        .{ .first = asciiGid('Y'), .pairs = &p_Y },
        .{ .first = asciiGid('f'), .pairs = &p_f },
        .{ .first = GID_Q_LONG, .pairs = &p_Qlong },
    });
    const l0_st1 = try buildGposPairFmt2(allocator);
    const l0 = try wrapLookup(allocator, 2, .{ .ignore_marks = true }, &.{ l0_st0, l0_st1 });

    // Lookup 1 (dist): Type 1 Single Positioning (optical sidebearing / tracking on small caps & punctuation)
    const l1_st0 = try buildGposSingleFmt1(allocator, &.{ asciiGid('!'), asciiGid(':'), asciiGid(';'), asciiGid('?') }, 14, 24);
    const l1 = try wrapLookup(allocator, 1, .{}, &.{l1_st0});

    // Lookup 2 (mark): Type 4 Mark-to-Base Attachment
    const l2_st0 = try buildGposMarkToBaseFmt1(allocator);
    const l2 = try wrapLookup(allocator, 4, .{}, &.{l2_st0});

    // Lookup 3 (mark): Type 5 Mark-to-Ligature Attachment
    const l3_st0 = try buildGposMarkToLigFmt1(allocator);
    const l3 = try wrapLookup(allocator, 5, .{}, &.{l3_st0});

    // Lookup 4 (mkmk): Type 6 Mark-to-Mark Attachment (filtered to above marks = class 1)
    const l4_st0 = try buildGposMarkToMarkFmt1(allocator);
    const l4 = try wrapLookup(allocator, 6, .{ .mark_attachment_type = 1 }, &.{l4_st0});

    const features = [_]FeatureSpec{
        .{ .tag = otf.TAG_DIST, .lookups = &.{1} },
        .{ .tag = otf.TAG_KERN, .lookups = &.{0} },
        .{ .tag = otf.TAG_MARK, .lookups = &.{ 2, 3 } },
        .{ .tag = otf.TAG_MKMK, .lookups = &.{4} },
    };

    var b = Buf{ .allocator = allocator };
    try writeLayoutLists(&b, &features, &.{ l0, l1, l2, l3, l4 });
    return b.bytes.items;
}

/// Build a complete big-endian OpenType SFNT font binary in memory.
pub fn buildFontBinary(allocator: std.mem.Allocator) ![]const u8 {
    const t_gdef = try buildGdefTable(allocator);
    const t_gpos = try buildGposTable(allocator);
    const t_gsub = try buildGsubTable(allocator);
    const t_cmap = try buildCmapTable(allocator);
    const t_hmtx = try buildHmtxTable(allocator);

    // SFNT tables sorted alphabetically by tag: GDEF, GPOS, GSUB, cmap, hmtx
    const TableEntry = struct { tag: otf.Tag, data: []const u8 };
    const entries = [_]TableEntry{
        .{ .tag = otf.TAG_GDEF, .data = t_gdef },
        .{ .tag = otf.TAG_GPOS, .data = t_gpos },
        .{ .tag = otf.TAG_GSUB, .data = t_gsub },
        .{ .tag = otf.TAG_CMAP, .data = t_cmap },
        .{ .tag = otf.TAG_HMTX, .data = t_hmtx },
    };

    var sfnt = Buf{ .allocator = allocator };
    // SFNT Offset Table (12 bytes)
    try sfnt.writeU32(otf.makeTag("OTTO"));
    try sfnt.writeU16(@intCast(entries.len));
    try sfnt.writeU16(64); // searchRange
    try sfnt.writeU16(2); // entrySelector
    try sfnt.writeU16(16); // rangeShift

    // Table Directory (5 * 16 = 80 bytes)
    var off_patches: [5]usize = undefined;
    for (entries, 0..) |e, i| {
        try sfnt.writeU32(e.tag);
        try sfnt.writeU32(0); // checksum placeholder
        off_patches[i] = sfnt.pos();
        try sfnt.writeU32(0); // offset placeholder
        try sfnt.writeU32(@intCast(e.data.len));
    }

    for (entries, 0..) |e, i| {
        try sfnt.pad4();
        sfnt.patchU32(off_patches[i], @intCast(sfnt.pos()));
        try sfnt.bytes.appendSlice(allocator, e.data);
    }
    try sfnt.pad4();

    return sfnt.bytes.items;
}
