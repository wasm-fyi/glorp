const std = @import("std");
const otf = @import("otf_reader.zig");
const buf_mod = @import("buffer.zig");

pub const FeatureRequest = struct {
    tag: otf.Tag,
    value: u32 = 1, // 0 = disabled, >=1 = enabled (for `salt`, 1-based alternate index)
};

pub const LookupEntry = struct {
    index: u16,
    arg: u32,
};

pub const ShapePlan = struct {
    gsub_lookups: [32]LookupEntry = undefined,
    gsub_len: usize = 0,
    gpos_lookups: [32]LookupEntry = undefined,
    gpos_len: usize = 0,

    pub fn compile(
        font: *const otf.FontTables,
        script_tag: otf.Tag,
        features: []const FeatureRequest,
    ) ShapePlan {
        var plan = ShapePlan{};
        plan.gsub_len = collectLookups(font.gsub, script_tag, features, &plan.gsub_lookups);
        plan.gpos_len = collectLookups(font.gpos, script_tag, features, &plan.gpos_lookups);
        return plan;
    }

    fn collectLookups(
        layout: otf.BinView,
        script_tag: otf.Tag,
        features: []const FeatureRequest,
        out: *[32]LookupEntry,
    ) usize {
        const lang = otf.findLangSys(layout, script_tag, null) orelse return 0;
        const fl_off = layout.readU16(6) orelse return 0;
        const fl = layout.sub(fl_off) orelse return 0;
        const total_feats = fl.readU16(0) orelse return 0;
        const lang_feat_count = lang.readU16(4) orelse return 0;

        var count: usize = 0;
        var i: usize = 0;
        while (i < lang_feat_count) : (i += 1) {
            const fidx = lang.readU16(6 + i * 2) orelse continue;
            if (fidx >= total_feats) continue;
            const rec = 2 + @as(usize, fidx) * 6;
            const ftag = fl.readU32(rec) orelse continue;
            const foff = fl.readU16(rec + 4) orelse continue;

            // Check requested feature enablement
            var enabled_val: u32 = 0;
            for (features) |req| {
                if (req.tag == ftag) {
                    enabled_val = req.value;
                    break;
                }
            }
            if (enabled_val == 0) continue;

            const ftbl = fl.sub(foff) orelse continue;
            const lcount = ftbl.readU16(2) orelse continue;
            var j: usize = 0;
            while (j < lcount) : (j += 1) {
                const lidx = ftbl.readU16(4 + j * 2) orelse continue;
                var dup = false;
                for (out[0..count]) |*existing| {
                    if (existing.index == lidx) {
                        existing.arg = enabled_val;
                        dup = true;
                        break;
                    }
                }
                if (!dup and count < out.len) {
                    out[count] = .{ .index = lidx, .arg = enabled_val };
                    count += 1;
                }
            }
        }

        // OpenType spec: lookups MUST execute in ascending LookupList index order
        std.sort.insertion(LookupEntry, out[0..count], {}, struct {
            fn lessThan(_: void, a: LookupEntry, b: LookupEntry) bool {
                return a.index < b.index;
            }
        }.lessThan);
        return count;
    }
};

pub const ShapeStats = struct {
    gsub_substitutions: u32 = 0,
    gsub_ligatures: u32 = 0,
    gsub_contextual_hits: u32 = 0,
    gpos_kerns: u32 = 0,
    gpos_marks: u32 = 0,
};

pub fn shape(
    font: *const otf.FontTables,
    plan: *const ShapePlan,
    buf: *buf_mod.GlyphBuffer,
    text: []const u8,
) !ShapeStats {
    var stats = ShapeStats{};
    buf.clear();
    try buf.addUtf8(text);
    buf.reorderMarks();
    buf.mapToGlyphs(font);

    // Phase 1: GSUB
    for (plan.gsub_lookups[0..plan.gsub_len]) |entry| {
        try applyGsubLookup(font, buf, entry.index, entry.arg, &stats, 0);
    }

    // Phase 2: Initialize metrics & GPOS
    try buf.initPositions(font);
    for (plan.gpos_lookups[0..plan.gpos_len]) |entry| {
        applyGposLookup(font, buf, entry.index, &stats);
    }

    // Phase 3: Propagate recursive mark attachment chains into final screen-space offsets
    buf.propagateAttachments();
    return stats;
}

fn applyGsubLookup(
    font: *const otf.FontTables,
    buf: *buf_mod.GlyphBuffer,
    lookup_index: u16,
    arg: u32,
    stats: *ShapeStats,
    depth: u8,
) !void {
    if (depth > 4) return;
    const lv = otf.getLookupView(font.gsub, lookup_index) orelse return;
    const ltype = lv.readU16(0) orelse return;
    const flag: otf.LookupFlag = @bitCast(lv.readU16(2) orelse return);
    const st_count = lv.readU16(4) orelse return;

    var idx: usize = 0;
    while (idx < buf.info.items.len) {
        if (buf.shouldSkip(idx, flag)) {
            idx += 1;
            continue;
        }
        var applied = false;
        var s: usize = 0;
        while (s < st_count) : (s += 1) {
            const st_off = lv.readU16(6 + s * 2) orelse continue;
            const st = lv.sub(st_off) orelse continue;
            const step = try applyGsubSubtable(font, buf, ltype, flag, st, idx, arg, stats, depth);
            if (step > 0) {
                idx += step;
                applied = true;
                break;
            }
        }
        if (!applied) idx += 1;
    }
}

fn applyGsubAtIndex(
    font: *const otf.FontTables,
    buf: *buf_mod.GlyphBuffer,
    lookup_index: u16,
    idx: usize,
    arg: u32,
    stats: *ShapeStats,
    depth: u8,
) std.mem.Allocator.Error!usize {
    if (depth > 4 or idx >= buf.info.items.len) return 0;
    const lv = otf.getLookupView(font.gsub, lookup_index) orelse return 0;
    const ltype = lv.readU16(0) orelse return 0;
    const flag: otf.LookupFlag = @bitCast(lv.readU16(2) orelse return 0);
    const st_count = lv.readU16(4) orelse return 0;
    if (buf.shouldSkip(idx, flag)) return 0;

    var s: usize = 0;
    while (s < st_count) : (s += 1) {
        const st_off = lv.readU16(6 + s * 2) orelse continue;
        const st = lv.sub(st_off) orelse continue;
        const step = try applyGsubSubtable(font, buf, ltype, flag, st, idx, arg, stats, depth);
        if (step > 0) return step;
    }
    return 0;
}

fn applyGsubSubtable(
    font: *const otf.FontTables,
    buf: *buf_mod.GlyphBuffer,
    ltype: u16,
    flag: otf.LookupFlag,
    st: otf.BinView,
    idx: usize,
    arg: u32,
    stats: *ShapeStats,
    depth: u8,
) std.mem.Allocator.Error!usize {
    const gid: u16 = @intCast(buf.info.items[idx].codepoint);
    const fmt = st.readU16(0) orelse return 0;

    switch (ltype) {
        1 => { // Single Substitution
            const cov_off = st.readU16(2) orelse return 0;
            const cov = st.sub(cov_off) orelse return 0;
            const cov_idx = otf.lookupCoverage(cov, gid) orelse return 0;
            if (fmt == 1) {
                const delta = st.readI16(4) orelse return 0;
                const new_gid: u16 = @intCast(@as(u32, @bitCast(@as(i32, gid) + @as(i32, delta))) & 0xFFFF);
                buf.info.items[idx].codepoint = new_gid;
                buf.refreshGlyphProps(idx, font);
                stats.gsub_substitutions += 1;
                return 1;
            } else if (fmt == 2) {
                const gcount = st.readU16(4) orelse return 0;
                if (cov_idx >= gcount) return 0;
                const new_gid = st.readU16(6 + @as(usize, cov_idx) * 2) orelse return 0;
                buf.info.items[idx].codepoint = new_gid;
                buf.refreshGlyphProps(idx, font);
                stats.gsub_substitutions += 1;
                return 1;
            }
            return 0;
        },
        2 => { // Multiple Substitution (1 -> N)
            if (fmt != 1) return 0;
            const cov_off = st.readU16(2) orelse return 0;
            const cov = st.sub(cov_off) orelse return 0;
            const cov_idx = otf.lookupCoverage(cov, gid) orelse return 0;
            const seq_count = st.readU16(4) orelse return 0;
            if (cov_idx >= seq_count) return 0;
            const seq_off = st.readU16(6 + @as(usize, cov_idx) * 2) orelse return 0;
            const seq = st.sub(seq_off) orelse return 0;
            const gcount = seq.readU16(0) orelse return 0;
            if (gcount == 0 or gcount > 8) return 0;
            var out_glyphs: [8]u16 = undefined;
            for (0..gcount) |k| {
                out_glyphs[k] = seq.readU16(2 + k * 2) orelse return 0;
            }
            try buf.replaceOneWithMany(idx, out_glyphs[0..gcount], font);
            stats.gsub_substitutions += 1;
            return gcount;
        },
        3 => { // Alternate Substitution
            if (fmt != 1) return 0;
            const cov_off = st.readU16(2) orelse return 0;
            const cov = st.sub(cov_off) orelse return 0;
            const cov_idx = otf.lookupCoverage(cov, gid) orelse return 0;
            const set_count = st.readU16(4) orelse return 0;
            if (cov_idx >= set_count) return 0;
            const set_off = st.readU16(6 + @as(usize, cov_idx) * 2) orelse return 0;
            const set = st.sub(set_off) orelse return 0;
            const alt_count = set.readU16(0) orelse return 0;
            if (alt_count == 0) return 0;
            const sel: usize = if (arg > 0) @min(@as(usize, arg - 1), alt_count - 1) else 0;
            const new_gid = set.readU16(2 + sel * 2) orelse return 0;
            buf.info.items[idx].codepoint = new_gid;
            buf.refreshGlyphProps(idx, font);
            stats.gsub_substitutions += 1;
            return 1;
        },
        4 => { // Ligature Substitution (N -> 1, skipping marks according to LookupFlag)
            if (fmt != 1) return 0;
            const cov_off = st.readU16(2) orelse return 0;
            const cov = st.sub(cov_off) orelse return 0;
            const cov_idx = otf.lookupCoverage(cov, gid) orelse return 0;
            const set_count = st.readU16(4) orelse return 0;
            if (cov_idx >= set_count) return 0;
            const set_off = st.readU16(6 + @as(usize, cov_idx) * 2) orelse return 0;
            const set = st.sub(set_off) orelse return 0;
            const lig_count = set.readU16(0) orelse return 0;

            var match_indices: [8]usize = undefined;
            var li: usize = 0;
            while (li < lig_count) : (li += 1) {
                const lig_off = set.readU16(2 + li * 2) orelse continue;
                const lig = set.sub(lig_off) orelse continue;
                const lig_glyph = lig.readU16(0) orelse continue;
                const comp_count = lig.readU16(2) orelse continue;
                if (comp_count < 2 or comp_count > 8) continue;

                match_indices[0] = idx;
                var cur = idx;
                var matched = true;
                var ci: usize = 1;
                while (ci < comp_count) : (ci += 1) {
                    const want = lig.readU16(4 + (ci - 1) * 2) orelse {
                        matched = false;
                        break;
                    };
                    const nxt = buf.nextMatching(cur + 1, flag) orelse {
                        matched = false;
                        break;
                    };
                    if (buf.info.items[nxt].codepoint != want) {
                        matched = false;
                        break;
                    }
                    match_indices[ci] = nxt;
                    cur = nxt;
                }

                if (matched) {
                    buf.applyLigature(match_indices[0..comp_count], lig_glyph, font);
                    stats.gsub_ligatures += 1;
                    return 1;
                }
            }
            return 0;
        },
        6 => { // Chaining Contextual Substitution (Format 3 Coverage-based)
            if (fmt != 3) return 0;
            var pos: usize = 2;
            const bt_count = st.readU16(pos) orelse return 0;
            pos += 2;
            const bt_off = pos;
            pos += @as(usize, bt_count) * 2;

            const in_count = st.readU16(pos) orelse return 0;
            pos += 2;
            const in_off = pos;
            pos += @as(usize, in_count) * 2;

            const la_count = st.readU16(pos) orelse return 0;
            pos += 2;
            const la_off = pos;
            pos += @as(usize, la_count) * 2;

            const seq_lookup_count = st.readU16(pos) orelse return 0;
            pos += 2;
            const seq_off = pos;

            if (in_count == 0 or in_count > 8) return 0;

            // 1. Match input sequence starting at idx
            var input_indices: [8]usize = undefined;
            var cur = idx;
            for (0..in_count) |k| {
                if (k > 0) {
                    cur = buf.nextMatching(cur + 1, flag) orelse return 0;
                }
                const c_off = st.readU16(in_off + k * 2) orelse return 0;
                const cov = st.sub(c_off) orelse return 0;
                if (otf.lookupCoverage(cov, @intCast(buf.info.items[cur].codepoint)) == null) return 0;
                input_indices[k] = cur;
            }
            const last_input = input_indices[in_count - 1];

            // 2. Match backtrack sequence (in reverse order before idx)
            var bt_cur = idx;
            for (0..bt_count) |k| {
                bt_cur = buf.prevMatching(bt_cur, flag) orelse return 0;
                const c_off = st.readU16(bt_off + k * 2) orelse return 0;
                const cov = st.sub(c_off) orelse return 0;
                if (otf.lookupCoverage(cov, @intCast(buf.info.items[bt_cur].codepoint)) == null) return 0;
            }

            // 3. Match lookahead sequence (after last_input)
            var la_cur = last_input;
            for (0..la_count) |k| {
                la_cur = buf.nextMatching(la_cur + 1, flag) orelse return 0;
                const c_off = st.readU16(la_off + k * 2) orelse return 0;
                const cov = st.sub(c_off) orelse return 0;
                if (otf.lookupCoverage(cov, @intCast(buf.info.items[la_cur].codepoint)) == null) return 0;
            }

            // 4. All contexts matched — execute nested SequenceLookupRecords
            var any = false;
            for (0..seq_lookup_count) |k| {
                const seq_idx = st.readU16(seq_off + k * 4) orelse continue;
                const nested_lidx = st.readU16(seq_off + k * 4 + 2) orelse continue;
                if (seq_idx >= in_count) continue;
                const step = try applyGsubAtIndex(font, buf, nested_lidx, input_indices[seq_idx], arg, stats, depth + 1);
                if (step > 0) any = true;
            }
            if (any) {
                stats.gsub_contextual_hits += 1;
                return in_count;
            }
            return 0;
        },
        else => return 0,
    }
}

inline fn applyValueRecordDirect(p: *buf_mod.GlyphPos, vr: otf.ValueRecord) void {
    p.x_offset += vr.x_placement;
    p.y_offset += vr.y_placement;
    p.x_advance += vr.x_advance;
    p.y_advance += vr.y_advance;
}

fn applyGposLookup(
    font: *const otf.FontTables,
    buf: *buf_mod.GlyphBuffer,
    lookup_index: u16,
    stats: *ShapeStats,
) void {
    const lv = otf.getLookupView(font.gpos, lookup_index) orelse return;
    const ltype = lv.readU16(0) orelse return;
    const flag: otf.LookupFlag = @bitCast(lv.readU16(2) orelse return);
    const st_count = lv.readU16(4) orelse return;

    var idx: usize = 0;
    while (idx < buf.info.items.len) {
        if (buf.shouldSkip(idx, flag)) {
            idx += 1;
            continue;
        }
        var step: usize = 0;
        var s: usize = 0;
        while (s < st_count) : (s += 1) {
            const st_off = lv.readU16(6 + s * 2) orelse continue;
            const st = lv.sub(st_off) orelse continue;
            step = applyGposSubtable(buf, ltype, flag, st, idx, stats);
            if (step > 0) break;
        }
        idx += if (step > 0) step else 1;
    }
}

fn applyGposSubtable(
    buf: *buf_mod.GlyphBuffer,
    ltype: u16,
    flag: otf.LookupFlag,
    st: otf.BinView,
    idx: usize,
    stats: *ShapeStats,
) usize {
    const gid: u16 = @intCast(buf.info.items[idx].codepoint);
    const fmt = st.readU16(0) orelse return 0;

    switch (ltype) {
        1 => { // Single Adjustment
            const cov_off = st.readU16(2) orelse return 0;
            const cov = st.sub(cov_off) orelse return 0;
            const cov_idx = otf.lookupCoverage(cov, gid) orelse return 0;
            const vf: otf.ValueFormat = @bitCast(st.readU16(4) orelse return 0);
            if (fmt == 1) {
                const vr = otf.readValueRecord(st, 6, vf);
                applyValueRecordDirect(&buf.pos.items[idx], vr);
                stats.gpos_kerns += 1;
                return 1;
            } else if (fmt == 2) {
                const vcount = st.readU16(6) orelse return 0;
                if (cov_idx >= vcount) return 0;
                const vr = otf.readValueRecord(st, 8 + @as(usize, cov_idx) * vf.byteSize(), vf);
                applyValueRecordDirect(&buf.pos.items[idx], vr);
                stats.gpos_kerns += 1;
                return 1;
            }
            return 0;
        },
        2 => { // Pair Adjustment (Format 1 explicit pairs, Format 2 class kerning matrix)
            const cov_off = st.readU16(2) orelse return 0;
            const cov = st.sub(cov_off) orelse return 0;
            const cov_idx = otf.lookupCoverage(cov, gid) orelse return 0;
            const vf1: otf.ValueFormat = @bitCast(st.readU16(4) orelse return 0);
            const vf2: otf.ValueFormat = @bitCast(st.readU16(6) orelse return 0);
            const next_idx = buf.nextMatching(idx + 1, flag) orelse return 0;
            const gid2: u16 = @intCast(buf.info.items[next_idx].codepoint);

            if (fmt == 1) {
                const ps_count = st.readU16(8) orelse return 0;
                if (cov_idx >= ps_count) return 0;
                const ps_off = st.readU16(10 + @as(usize, cov_idx) * 2) orelse return 0;
                const ps = st.sub(ps_off) orelse return 0;
                const pv_count = ps.readU16(0) orelse return 0;
                const sz1 = vf1.byteSize();
                const sz2 = vf2.byteSize();
                const rec_sz = 2 + sz1 + sz2;

                // Binary search PairValueRecords by secondGlyph
                var lo: usize = 0;
                var hi: usize = pv_count;
                while (lo < hi) {
                    const mid = lo + ((hi - lo) >> 1);
                    const off = 2 + mid * rec_sz;
                    const sg = ps.readU16(off) orelse return 0;
                    if (sg < gid2) {
                        lo = mid + 1;
                    } else if (sg > gid2) {
                        hi = mid;
                    } else {
                        const vr1 = otf.readValueRecord(ps, off + 2, vf1);
                        const vr2 = otf.readValueRecord(ps, off + 2 + sz1, vf2);
                        applyValueRecordDirect(&buf.pos.items[idx], vr1);
                        applyValueRecordDirect(&buf.pos.items[next_idx], vr2);
                        stats.gpos_kerns += 1;
                        return 1;
                    }
                }
                return 0;
            } else if (fmt == 2) {
                const cd1_off = st.readU16(8) orelse return 0;
                const cd2_off = st.readU16(10) orelse return 0;
                const c1_count = st.readU16(12) orelse return 0;
                const c2_count = st.readU16(14) orelse return 0;
                const cd1 = st.sub(cd1_off) orelse return 0;
                const cd2 = st.sub(cd2_off) orelse return 0;
                const c1 = otf.lookupClassDef(cd1, gid);
                const c2 = otf.lookupClassDef(cd2, gid2);
                if (c1 >= c1_count or c2 >= c2_count) return 0;
                const sz1 = vf1.byteSize();
                const sz2 = vf2.byteSize();
                const cell_sz = sz1 + sz2;
                const off = 16 + (@as(usize, c1) * @as(usize, c2_count) + @as(usize, c2)) * cell_sz;
                const vr1 = otf.readValueRecord(st, off, vf1);
                const vr2 = otf.readValueRecord(st, off + sz1, vf2);
                if (vr1.x_advance != 0 or vr1.x_placement != 0 or vr2.x_placement != 0 or vr2.x_advance != 0) {
                    applyValueRecordDirect(&buf.pos.items[idx], vr1);
                    applyValueRecordDirect(&buf.pos.items[next_idx], vr2);
                    stats.gpos_kerns += 1;
                    return 1;
                }
                return 0;
            }
            return 0;
        },
        4 => { // Mark-to-Base Attachment
            if (fmt != 1) return 0;
            const mark_cov = st.sub(st.readU16(2) orelse return 0) orelse return 0;
            const mark_idx = otf.lookupCoverage(mark_cov, gid) orelse return 0;
            // Find preceding base glyph (skipping intervening marks)
            var base_i: usize = idx;
            var found_base = false;
            while (base_i > 0) {
                base_i -= 1;
                const gc = buf.info.items[base_i].glyph_class;
                if (gc == .mark) continue;
                if (gc == .base) found_base = true;
                break;
            }
            if (!found_base) return 0;

            const base_gid: u16 = @intCast(buf.info.items[base_i].codepoint);
            const base_cov = st.sub(st.readU16(4) orelse return 0) orelse return 0;
            const base_idx = otf.lookupCoverage(base_cov, base_gid) orelse return 0;
            const mark_class_count = st.readU16(6) orelse return 0;
            const mark_arr = st.sub(st.readU16(8) orelse return 0) orelse return 0;
            const base_arr = st.sub(st.readU16(10) orelse return 0) orelse return 0;

            const mcount = mark_arr.readU16(0) orelse return 0;
            if (mark_idx >= mcount) return 0;
            const mclass = mark_arr.readU16(2 + @as(usize, mark_idx) * 4) orelse return 0;
            const manchor_off = mark_arr.readU16(2 + @as(usize, mark_idx) * 4 + 2) orelse return 0;
            if (mclass >= mark_class_count) return 0;
            const manchor = otf.readAnchor(mark_arr, manchor_off) orelse return 0;

            const bcount = base_arr.readU16(0) orelse return 0;
            if (base_idx >= bcount) return 0;
            const banchor_off = base_arr.readU16(2 + (@as(usize, base_idx) * @as(usize, mark_class_count) + @as(usize, mclass)) * 2) orelse return 0;
            const banchor = otf.readAnchor(base_arr, banchor_off) orelse return 0;

            buf.pos.items[idx].x_offset = @as(i32, banchor.x) - @as(i32, manchor.x);
            buf.pos.items[idx].y_offset = @as(i32, banchor.y) - @as(i32, manchor.y);
            buf.pos.items[idx].attach_chain = @intCast(@as(i32, @intCast(base_i)) - @as(i32, @intCast(idx)));
            stats.gpos_marks += 1;
            return 1;
        },
        5 => { // Mark-to-Ligature Attachment
            if (fmt != 1) return 0;
            const mark_cov = st.sub(st.readU16(2) orelse return 0) orelse return 0;
            const mark_idx = otf.lookupCoverage(mark_cov, gid) orelse return 0;
            var lig_i: usize = idx;
            var found_lig = false;
            while (lig_i > 0) {
                lig_i -= 1;
                const gc = buf.info.items[lig_i].glyph_class;
                if (gc == .mark) continue;
                if (gc == .ligature) found_lig = true;
                break;
            }
            if (!found_lig) return 0;

            const lig_gid: u16 = @intCast(buf.info.items[lig_i].codepoint);
            const lig_cov = st.sub(st.readU16(4) orelse return 0) orelse return 0;
            const lig_idx = otf.lookupCoverage(lig_cov, lig_gid) orelse return 0;
            const mark_class_count = st.readU16(6) orelse return 0;
            const mark_arr = st.sub(st.readU16(8) orelse return 0) orelse return 0;
            const lig_arr = st.sub(st.readU16(10) orelse return 0) orelse return 0;

            const mcount = mark_arr.readU16(0) orelse return 0;
            if (mark_idx >= mcount) return 0;
            const mclass = mark_arr.readU16(2 + @as(usize, mark_idx) * 4) orelse return 0;
            const manchor_off = mark_arr.readU16(2 + @as(usize, mark_idx) * 4 + 2) orelse return 0;
            if (mclass >= mark_class_count) return 0;
            const manchor = otf.readAnchor(mark_arr, manchor_off) orelse return 0;

            const lcount = lig_arr.readU16(0) orelse return 0;
            if (lig_idx >= lcount) return 0;
            const lig_attach_off = lig_arr.readU16(2 + @as(usize, lig_idx) * 2) orelse return 0;
            const lig_attach = lig_arr.sub(lig_attach_off) orelse return 0;
            const comp_count = lig_attach.readU16(0) orelse return 0;
            if (comp_count == 0) return 0;

            // Select component matching mark's tracked lig_comp (or last component)
            const comp: usize = if (buf.info.items[idx].lig_id != 0 and buf.info.items[idx].lig_id == buf.info.items[lig_i].lig_id)
                @min(@as(usize, buf.info.items[idx].lig_comp), comp_count - 1)
            else
                comp_count - 1;

            const lanchor_off = lig_attach.readU16(2 + (comp * @as(usize, mark_class_count) + @as(usize, mclass)) * 2) orelse return 0;
            const lanchor = otf.readAnchor(lig_attach, lanchor_off) orelse return 0;

            buf.pos.items[idx].x_offset = @as(i32, lanchor.x) - @as(i32, manchor.x);
            buf.pos.items[idx].y_offset = @as(i32, lanchor.y) - @as(i32, manchor.y);
            buf.pos.items[idx].attach_chain = @intCast(@as(i32, @intCast(lig_i)) - @as(i32, @intCast(idx)));
            stats.gpos_marks += 1;
            return 1;
        },
        6 => { // Mark-to-Mark Attachment
            if (fmt != 1) return 0;
            const m1_cov = st.sub(st.readU16(2) orelse return 0) orelse return 0;
            const m1_idx = otf.lookupCoverage(m1_cov, gid) orelse return 0;
            const prev_i = buf.prevMatching(idx, flag) orelse return 0;
            if (buf.info.items[prev_i].glyph_class != .mark) return 0;

            const prev_gid: u16 = @intCast(buf.info.items[prev_i].codepoint);
            const m2_cov = st.sub(st.readU16(4) orelse return 0) orelse return 0;
            const m2_idx = otf.lookupCoverage(m2_cov, prev_gid) orelse return 0;
            const mark_class_count = st.readU16(6) orelse return 0;
            const m1_arr = st.sub(st.readU16(8) orelse return 0) orelse return 0;
            const m2_arr = st.sub(st.readU16(10) orelse return 0) orelse return 0;

            const m1_count = m1_arr.readU16(0) orelse return 0;
            if (m1_idx >= m1_count) return 0;
            const mclass = m1_arr.readU16(2 + @as(usize, m1_idx) * 4) orelse return 0;
            const m1_anchor_off = m1_arr.readU16(2 + @as(usize, m1_idx) * 4 + 2) orelse return 0;
            if (mclass >= mark_class_count) return 0;
            const m1_anchor = otf.readAnchor(m1_arr, m1_anchor_off) orelse return 0;

            const m2_count = m2_arr.readU16(0) orelse return 0;
            if (m2_idx >= m2_count) return 0;
            const m2_anchor_off = m2_arr.readU16(2 + (@as(usize, m2_idx) * @as(usize, mark_class_count) + @as(usize, mclass)) * 2) orelse return 0;
            const m2_anchor = otf.readAnchor(m2_arr, m2_anchor_off) orelse return 0;

            buf.pos.items[idx].x_offset = @as(i32, m2_anchor.x) - @as(i32, m1_anchor.x);
            buf.pos.items[idx].y_offset = @as(i32, m2_anchor.y) - @as(i32, m1_anchor.y);
            buf.pos.items[idx].attach_chain = @intCast(@as(i32, @intCast(prev_i)) - @as(i32, @intCast(idx)));
            stats.gpos_marks += 1;
            return 1;
        },
        else => return 0,
    }
}
