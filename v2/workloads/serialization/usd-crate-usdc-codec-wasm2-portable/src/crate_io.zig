const std = @import("std");
const ic = @import("int_coding.zig");
const vr = @import("value_rep.zig");
const tables_mod = @import("tables.zig");

pub const MAGIC = "PXR-USDC";
pub const VERSION_BYTES = [8]u8{ 0, 8, 0, 0, 0, 0, 0, 0 };
pub const BOOTSTRAP_SIZE: usize = 88; // 8B magic + 8B version + 8B toc_offset + 64B reserved

pub const SectionRecord = struct {
    name: [16]u8,
    start: u64,
    size: u64,
};

pub const CrateWriter = struct {
    gpa: std.mem.Allocator,
    buf: std.ArrayListUnmanaged(u8) = .empty,
    tables: tables_mod.CrateTables,

    pub fn init(gpa: std.mem.Allocator) !CrateWriter {
        var self = CrateWriter{
            .gpa = gpa,
            .buf = .empty,
            .tables = try tables_mod.CrateTables.init(gpa),
        };
        try self.buf.ensureTotalCapacity(gpa, 256 * 1024);
        // Reserve Bootstrap header at offset 0
        try self.buf.appendSlice(gpa, MAGIC);
        try self.buf.appendSlice(gpa, &VERSION_BYTES);
        try self.buf.appendNTimes(gpa, 0, BOOTSTRAP_SIZE - 16);
        return self;
    }

    fn alignTo(self: *CrateWriter, alignment: usize) !void {
        const rem = self.buf.items.len % alignment;
        if (rem != 0) {
            try self.buf.appendNTimes(self.gpa, 0, alignment - rem);
        }
    }

    fn writeU32(self: *CrateWriter, v: u32) !void {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, v, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    fn writeU64(self: *CrateWriter, v: u64) !void {
        var b: [8]u8 = undefined;
        std.mem.writeInt(u64, &b, v, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    fn writeF32(self: *CrateWriter, v: f32) !void {
        try self.writeU32(@bitCast(v));
    }

    fn writeF64(self: *CrateWriter, v: f64) !void {
        try self.writeU64(@bitCast(v));
    }

    /// Write out-of-line Vec3f scalar
    pub fn writeVec3f(self: *CrateWriter, v: vr.Vec3f) !vr.ValueRep {
        try self.alignTo(4);
        const off: u64 = @intCast(self.buf.items.len);
        try self.writeF32(v.x);
        try self.writeF32(v.y);
        try self.writeF32(v.z);
        return vr.ValueRep.outOfLine(.vec3f_t, false, false, off);
    }

    /// Write out-of-line Matrix4d (128 bytes, 8-byte aligned)
    pub fn writeMatrix4d(self: *CrateWriter, mat: vr.Matrix4d) !vr.ValueRep {
        try self.alignTo(8);
        const off: u64 = @intCast(self.buf.items.len);
        for (mat.m) |val| try self.writeF64(val);
        return vr.ValueRep.outOfLine(.matrix4d_t, false, false, off);
    }

    /// Write LZ4-compressed Vec3fArray (points / normals / extent)
    pub fn writeVec3fArray(self: *CrateWriter, pts: []const vr.Vec3f) !vr.ValueRep {
        try self.alignTo(8);
        const off: u64 = @intCast(self.buf.items.len);
        const raw = try self.gpa.alloc(u8, pts.len * 12);
        for (pts, 0..) |p, i| {
            std.mem.writeInt(u32, raw[i * 12 ..][0..4], @bitCast(p.x), .little);
            std.mem.writeInt(u32, raw[i * 12 + 4 ..][0..4], @bitCast(p.y), .little);
            std.mem.writeInt(u32, raw[i * 12 + 8 ..][0..4], @bitCast(p.z), .little);
        }
        const comp = try ic.lz4Compress(self.gpa, raw);
        try self.writeU64(@intCast(pts.len));
        try self.writeU64(@intCast(comp.len));
        try self.buf.appendSlice(self.gpa, comp);
        return vr.ValueRep.outOfLine(.vec3f_t, true, true, off);
    }

    /// Write integer-coded IntArray (faceVertexCounts / faceVertexIndices)
    pub fn writeIntArray(self: *CrateWriter, ints: []const i32) !vr.ValueRep {
        try self.alignTo(8);
        const off: u64 = @intCast(self.buf.items.len);
        const comp = try ic.encodeInts(self.gpa, ints);
        try self.writeU64(@intCast(ints.len));
        try self.writeU64(@intCast(comp.len));
        try self.buf.appendSlice(self.gpa, comp);
        return vr.ValueRep.outOfLine(.int_t, true, true, off);
    }

    /// Write TokenVector (e.g., xformOpOrder)
    pub fn writeTokenVector(self: *CrateWriter, names: []const []const u8) !vr.ValueRep {
        try self.alignTo(8);
        const off: u64 = @intCast(self.buf.items.len);
        try self.writeU64(@intCast(names.len));
        for (names) |nm| {
            const tid = try self.tables.internToken(nm);
            try self.writeU32(tid);
        }
        return vr.ValueRep.outOfLine(.token_vector_t, false, false, off);
    }

    /// Write TimeSamples: array of f64 timecodes + array of ValueReps (e.g. keyframed Matrix4d / Vec3f)
    pub fn writeTimeSamples(self: *CrateWriter, times: []const f64, reps: []const vr.ValueRep) !vr.ValueRep {
        try self.alignTo(8);
        const off: u64 = @intCast(self.buf.items.len);
        try self.writeU64(@intCast(times.len));
        for (times) |t| try self.writeF64(t);
        for (reps) |r| try self.writeU64(r.bits);
        return vr.ValueRep.outOfLine(.time_samples_t, false, false, off);
    }

    /// Finalize all 6 OpenUSD Crate structural sections + memory64 TOC + patch Bootstrap
    pub fn finalize(self: *CrateWriter) ![]const u8 {
        var sections: [6]SectionRecord = undefined;

        // Section 0: TOKENS (null-terminated token pool, LZ4 compressed)
        try self.alignTo(8);
        const tok_start: u64 = @intCast(self.buf.items.len);
        var tok_pool = std.ArrayListUnmanaged(u8).empty;
        for (self.tables.tokens.items) |t| {
            try tok_pool.appendSlice(self.gpa, t);
            try tok_pool.append(self.gpa, 0);
        }
        const tok_comp = try ic.lz4Compress(self.gpa, tok_pool.items);
        try self.writeU64(@intCast(self.tables.tokens.items.len));
        try self.writeU64(@intCast(tok_pool.items.len));
        try self.writeU64(@intCast(tok_comp.len));
        try self.buf.appendSlice(self.gpa, tok_comp);
        sections[0] = makeSection("TOKENS", tok_start, @as(u64, @intCast(self.buf.items.len)) - tok_start);

        // Section 1: STRINGS
        try self.alignTo(8);
        const str_start: u64 = @intCast(self.buf.items.len);
        try self.writeU64(@intCast(self.tables.strings.items.len));
        for (self.tables.strings.items) |s_tok| {
            try self.writeU32(s_tok);
        }
        sections[1] = makeSection("STRINGS", str_start, @as(u64, @intCast(self.buf.items.len)) - str_start);

        // Section 2: FIELDS (integer-coded token indices + LZ4-compressed ValueRep 64-bit array)
        try self.alignTo(8);
        const fld_start: u64 = @intCast(self.buf.items.len);
        const nf = self.tables.fields.items.len;
        const f_toks = try self.gpa.alloc(i32, nf);
        const f_reps_raw = try self.gpa.alloc(u8, nf * 8);
        for (self.tables.fields.items, 0..) |f, i| {
            f_toks[i] = @intCast(f.token_idx);
            std.mem.writeInt(u64, f_reps_raw[i * 8 ..][0..8], f.value_rep.bits, .little);
        }
        const f_toks_comp = try ic.encodeInts(self.gpa, f_toks);
        const f_reps_comp = try ic.lz4Compress(self.gpa, f_reps_raw);
        try self.writeU64(@intCast(nf));
        try self.writeU64(@intCast(f_toks_comp.len));
        try self.buf.appendSlice(self.gpa, f_toks_comp);
        try self.writeU64(@intCast(f_reps_comp.len));
        try self.buf.appendSlice(self.gpa, f_reps_comp);
        sections[2] = makeSection("FIELDS", fld_start, @as(u64, @intCast(self.buf.items.len)) - fld_start);

        // Section 3: FIELDSETS (integer-coded field index runs with -1 terminators)
        try self.alignTo(8);
        const fs_start: u64 = @intCast(self.buf.items.len);
        const fs_comp = try ic.encodeInts(self.gpa, self.tables.fieldset_indices.items);
        try self.writeU64(@intCast(self.tables.fieldset_indices.items.len));
        try self.writeU64(@intCast(fs_comp.len));
        try self.buf.appendSlice(self.gpa, fs_comp);
        sections[3] = makeSection("FIELDSETS", fs_start, @as(u64, @intCast(self.buf.items.len)) - fs_start);

        // Section 4: PATHS (3 integer-coded parallel arrays: path_idx, elem_token, jump)
        try self.alignTo(8);
        const path_start: u64 = @intCast(self.buf.items.len);
        const cpaths = try self.tables.buildCompressedPaths();
        const np = cpaths.len;
        const p_idxs = try self.gpa.alloc(i32, np);
        const p_etoks = try self.gpa.alloc(i32, np);
        const p_jumps = try self.gpa.alloc(i32, np);
        for (cpaths, 0..) |cp, i| {
            p_idxs[i] = cp.path_idx;
            p_etoks[i] = cp.elem_token;
            p_jumps[i] = cp.jump;
        }
        const p_idxs_c = try ic.encodeInts(self.gpa, p_idxs);
        const p_etoks_c = try ic.encodeInts(self.gpa, p_etoks);
        const p_jumps_c = try ic.encodeInts(self.gpa, p_jumps);
        try self.writeU64(@intCast(np));
        try self.writeU64(@intCast(p_idxs_c.len));
        try self.buf.appendSlice(self.gpa, p_idxs_c);
        try self.writeU64(@intCast(p_etoks_c.len));
        try self.buf.appendSlice(self.gpa, p_etoks_c);
        try self.writeU64(@intCast(p_jumps_c.len));
        try self.buf.appendSlice(self.gpa, p_jumps_c);
        sections[4] = makeSection("PATHS", path_start, @as(u64, @intCast(self.buf.items.len)) - path_start);

        // Section 5: SPECS (3 integer-coded parallel arrays: path_idx, fieldset_idx, spec_type)
        try self.alignTo(8);
        const spec_start: u64 = @intCast(self.buf.items.len);
        const ns = self.tables.specs.items.len;
        const s_paths = try self.gpa.alloc(i32, ns);
        const s_fsets = try self.gpa.alloc(i32, ns);
        const s_types = try self.gpa.alloc(i32, ns);
        for (self.tables.specs.items, 0..) |sp, i| {
            s_paths[i] = @intCast(sp.path_idx);
            s_fsets[i] = @intCast(sp.fieldset_idx);
            s_types[i] = @intFromEnum(sp.spec_type);
        }
        const s_paths_c = try ic.encodeInts(self.gpa, s_paths);
        const s_fsets_c = try ic.encodeInts(self.gpa, s_fsets);
        const s_types_c = try ic.encodeInts(self.gpa, s_types);
        try self.writeU64(@intCast(ns));
        try self.writeU64(@intCast(s_paths_c.len));
        try self.buf.appendSlice(self.gpa, s_paths_c);
        try self.writeU64(@intCast(s_fsets_c.len));
        try self.buf.appendSlice(self.gpa, s_fsets_c);
        try self.writeU64(@intCast(s_types_c.len));
        try self.buf.appendSlice(self.gpa, s_types_c);
        sections[5] = makeSection("SPECS", spec_start, @as(u64, @intCast(self.buf.items.len)) - spec_start);

        // Write Table of Contents (TOC) at end of file
        try self.alignTo(8);
        const toc_offset: u64 = @intCast(self.buf.items.len);
        try self.writeU64(sections.len);
        for (sections) |sec| {
            try self.buf.appendSlice(self.gpa, &sec.name);
            try self.writeU64(sec.start);
            try self.writeU64(sec.size);
        }

        // Patch Bootstrap toc_offset at byte 16
        std.mem.writeInt(u64, self.buf.items[16..24], toc_offset, .little);
        return self.buf.items;
    }
};

fn makeSection(name: []const u8, start: u64, size: u64) SectionRecord {
    var rec = SectionRecord{
        .name = @splat(0),
        .start = start,
        .size = size,
    };
    const n = @min(name.len, 15);
    @memcpy(rec.name[0..n], name[0..n]);
    return rec;
}

pub const ReadVerification = struct {
    token_count: u64 = 0,
    string_count: u64 = 0,
    field_count: u64 = 0,
    fieldset_len: u64 = 0,
    path_count: u64 = 0,
    spec_count: u64 = 0,
    decoded_vertices: u64 = 0,
    decoded_indices: u64 = 0,
    decoded_time_samples: u64 = 0,
    world_bbox_hash: u64 = 0,
    path_tree_hash: u64 = 0,
};

/// Independent OpenUSD Crate Binary Reader & Scene Evaluator
pub const CrateReader = struct {
    gpa: std.mem.Allocator,
    data: []const u8,
    tokens: [][]const u8 = &.{},
    strings: []u32 = &.{},
    fields: []tables_mod.Field = &.{},
    fieldset_indices: []i32 = &.{},
    path_strings: [][]const u8 = &.{},
    path_parents: []?u32 = &.{},
    specs: []tables_mod.Spec = &.{},

    pub fn readAndVerify(gpa: std.mem.Allocator, data: []const u8) !ReadVerification {
        if (data.len < BOOTSTRAP_SIZE) return error.TruncatedCrate;
        if (!std.mem.eql(u8, data[0..8], MAGIC)) return error.InvalidMagic;
        if (data[8] != 0 or data[9] != 8) return error.UnsupportedCrateVersion;

        const toc_offset = std.mem.readInt(u64, data[16..24], .little);
        if (toc_offset + 8 > data.len) return error.InvalidTocOffset;

        var pos: usize = @intCast(toc_offset);
        const sec_count = readU64At(data, &pos);
        if (sec_count != 6) return error.InvalidSectionCount;

        var sec_tokens: SectionRecord = undefined;
        var sec_strings: SectionRecord = undefined;
        var sec_fields: SectionRecord = undefined;
        var sec_fsets: SectionRecord = undefined;
        var sec_paths: SectionRecord = undefined;
        var sec_specs: SectionRecord = undefined;

        for (0..6) |_| {
            if (pos + 32 > data.len) return error.TruncatedToc;
            var rec: SectionRecord = undefined;
            @memcpy(&rec.name, data[pos .. pos + 16]);
            pos += 16;
            rec.start = readU64At(data, &pos);
            rec.size = readU64At(data, &pos);
            if (rec.start + rec.size > data.len) return error.SectionOutOfBounds;

            const sname = std.mem.sliceTo(&rec.name, 0);
            if (std.mem.eql(u8, sname, "TOKENS")) sec_tokens = rec
            else if (std.mem.eql(u8, sname, "STRINGS")) sec_strings = rec
            else if (std.mem.eql(u8, sname, "FIELDS")) sec_fields = rec
            else if (std.mem.eql(u8, sname, "FIELDSETS")) sec_fsets = rec
            else if (std.mem.eql(u8, sname, "PATHS")) sec_paths = rec
            else if (std.mem.eql(u8, sname, "SPECS")) sec_specs = rec
            else return error.UnknownSection;
        }

        var reader = CrateReader{ .gpa = gpa, .data = data };
        try reader.loadTokens(sec_tokens);
        try reader.loadStrings(sec_strings);
        try reader.loadFields(sec_fields);
        try reader.loadFieldSets(sec_fsets);
        const path_hash = try reader.loadAndReconstructPaths(sec_paths);
        try reader.loadSpecs(sec_specs);

        // Traverse every spec, decode out-of-line transforms, meshes, and time-samples,
        // compose parent->child world transforms, and transform mesh vertices into world space!
        var prim_local_xform = std.AutoHashMapUnmanaged(u32, vr.Matrix4d).empty;
        var prim_world_xform = std.AutoHashMapUnmanaged(u32, vr.Matrix4d).empty;

        var total_verts: u64 = 0;
        var total_indices: u64 = 0;
        var total_ts: u64 = 0;
        var bbox_hash: u64 = 0xcbf29ce484222325;

        // Pass 1: collect local Matrix4d transforms from xformOp:transform attributes
        for (reader.specs) |sp| {
            if (sp.spec_type != .attribute) continue;
            const path_str = reader.path_strings[sp.path_idx];
            if (!std.mem.endsWith(u8, path_str, ".xformOp:transform")) continue;
            const parent_prim = reader.path_parents[sp.path_idx] orelse continue;

            var fi = sp.fieldset_idx;
            while (fi < reader.fieldset_indices.len and reader.fieldset_indices[fi] != -1) : (fi += 1) {
                const f = reader.fields[@intCast(reader.fieldset_indices[fi])];
                const fname = reader.tokens[f.token_idx];
                if (std.mem.eql(u8, fname, "default") and f.value_rep.valueType() == .matrix4d_t) {
                    const mat = reader.decodeMatrix4d(f.value_rep.payload());
                    try prim_local_xform.put(gpa, parent_prim, mat);
                } else if (std.mem.eql(u8, fname, "timeSamples") and f.value_rep.valueType() == .time_samples_t) {
                    const ts = try reader.decodeTimeSamplesHash(f.value_rep.payload());
                    total_ts += ts.count;
                    bbox_hash = mixU64(bbox_hash, ts.hash);
                    if (ts.first_mat) |m| {
                        try prim_local_xform.put(gpa, parent_prim, m);
                    }
                }
            }
        }

        // Compose world transforms for all prims in topological path order (parent_idx < child_idx)
        for (0..reader.path_strings.len) |pidx_usize| {
            const pidx: u32 = @intCast(pidx_usize);
            const local = prim_local_xform.get(pidx) orelse vr.Matrix4d.identity();
            const world = if (reader.path_parents[pidx]) |par|
                (prim_world_xform.get(par) orelse vr.Matrix4d.identity()).mul(local)
            else
                local;
            try prim_world_xform.put(gpa, pidx, world);
        }

        // Pass 2: decode all mesh geometry (points, normals, faceVertexIndices, faceVertexCounts)
        // and transform points into world space via composed Matrix4d
        for (reader.specs) |sp| {
            var fi = sp.fieldset_idx;
            while (fi < reader.fieldset_indices.len and reader.fieldset_indices[fi] != -1) : (fi += 1) {
                const f = reader.fields[@intCast(reader.fieldset_indices[fi])];
                const fname = reader.tokens[f.token_idx];
                const rep = f.value_rep;

                if (rep.isInlined()) {
                    bbox_hash = mixU64(bbox_hash, rep.bits ^ @as(u64, f.token_idx));
                    continue;
                }

                if (rep.isArray() and rep.valueType() == .vec3f_t and rep.isCompressed()) {
                    const pts = try reader.decodeVec3fArray(rep.payload());
                    total_verts += @intCast(pts.len);

                    const parent_prim = reader.path_parents[sp.path_idx] orelse 0;
                    const world_mat = prim_world_xform.get(parent_prim) orelse vr.Matrix4d.identity();
                    const is_points = std.mem.endsWith(u8, reader.path_strings[sp.path_idx], ".points");

                    var min_x: f32 = 1e30;
                    var max_x: f32 = -1e30;
                    var min_y: f32 = 1e30;
                    var max_y: f32 = -1e30;
                    var min_z: f32 = 1e30;
                    var max_z: f32 = -1e30;

                    for (pts) |pt| {
                        const wp = if (is_points) world_mat.transformPoint(pt) else pt;
                        min_x = @min(min_x, wp.x);
                        max_x = @max(max_x, wp.x);
                        min_y = @min(min_y, wp.y);
                        max_y = @max(max_y, wp.y);
                        min_z = @min(min_z, wp.z);
                        max_z = @max(max_z, wp.z);
                    }
                    const qx: i32 = @intFromFloat(@round((min_x + max_x) * 100.0));
                    const qy: i32 = @intFromFloat(@round((min_y + max_y) * 100.0));
                    const qz: i32 = @intFromFloat(@round((min_z + max_z) * 100.0));
                    bbox_hash = mixU64(bbox_hash, @as(u32, @bitCast(qx)));
                    bbox_hash = mixU64(bbox_hash, @as(u32, @bitCast(qy)));
                    bbox_hash = mixU64(bbox_hash, @as(u32, @bitCast(qz)));
                } else if (rep.isArray() and rep.valueType() == .int_t and rep.isCompressed()) {
                    const ints = try reader.decodeIntArray(rep.payload());
                    total_indices += @intCast(ints.len);
                    var acc: u64 = 0;
                    for (ints) |v| acc = (acc *% 31) +% @as(u32, @bitCast(v));
                    bbox_hash = mixU64(bbox_hash, acc);
                } else if (rep.valueType() == .vec3f_t and !rep.isArray()) {
                    const v = reader.decodeVec3f(rep.payload());
                    const bx: u32 = @bitCast(v.x);
                    const by: u32 = @bitCast(v.y);
                    const bz: u32 = @bitCast(v.z);
                    bbox_hash = mixU64(bbox_hash, @as(u64, bx) ^ (@as(u64, by) << 16) ^ (@as(u64, bz) << 32));
                } else if (rep.valueType() == .token_vector_t) {
                    const off: usize = @intCast(rep.payload());
                    var p = off;
                    const cnt = readU64At(data, &p);
                    for (0..@intCast(cnt)) |_| {
                        const tid = readU32At(data, &p);
                        bbox_hash = mixU64(bbox_hash, std.hash.Wyhash.hash(0, reader.tokens[tid]));
                    }
                } else if (std.mem.eql(u8, fname, "default") and rep.valueType() == .matrix4d_t) {
                    const m = reader.decodeMatrix4d(rep.payload());
                    const b0: u64 = @bitCast(m.m[12]);
                    const b1: u64 = @bitCast(m.m[13]);
                    bbox_hash = mixU64(bbox_hash, b0 ^ b1);
                }
            }
        }

        return .{
            .token_count = @intCast(reader.tokens.len),
            .string_count = @intCast(reader.strings.len),
            .field_count = @intCast(reader.fields.len),
            .fieldset_len = @intCast(reader.fieldset_indices.len),
            .path_count = @intCast(reader.path_strings.len),
            .spec_count = @intCast(reader.specs.len),
            .decoded_vertices = total_verts,
            .decoded_indices = total_indices,
            .decoded_time_samples = total_ts,
            .world_bbox_hash = bbox_hash,
            .path_tree_hash = path_hash,
        };
    }

    fn loadTokens(self: *CrateReader, sec: SectionRecord) !void {
        var pos: usize = @intCast(sec.start);
        const count: usize = @intCast(readU64At(self.data, &pos));
        const uncomp_len: usize = @intCast(readU64At(self.data, &pos));
        const comp_len: usize = @intCast(readU64At(self.data, &pos));
        const pool = try ic.lz4Decompress(self.gpa, self.data[pos .. pos + comp_len]);
        if (pool.len != uncomp_len) return error.CorruptTokens;

        const toks = try self.gpa.alloc([]const u8, count);
        var p: usize = 0;
        for (0..count) |i| {
            const start = p;
            while (p < pool.len and pool[p] != 0) : (p += 1) {}
            toks[i] = pool[start..p];
            if (p < pool.len) p += 1;
        }
        self.tokens = toks;
    }

    fn loadStrings(self: *CrateReader, sec: SectionRecord) !void {
        var pos: usize = @intCast(sec.start);
        const count: usize = @intCast(readU64At(self.data, &pos));
        const strs = try self.gpa.alloc(u32, count);
        for (0..count) |i| strs[i] = readU32At(self.data, &pos);
        self.strings = strs;
    }

    fn loadFields(self: *CrateReader, sec: SectionRecord) !void {
        var pos: usize = @intCast(sec.start);
        const count: usize = @intCast(readU64At(self.data, &pos));
        const tlen: usize = @intCast(readU64At(self.data, &pos));
        const toks = try ic.decodeInts(self.gpa, self.data[pos .. pos + tlen], count);
        pos += tlen;
        const rlen: usize = @intCast(readU64At(self.data, &pos));
        const reps_raw = try ic.lz4Decompress(self.gpa, self.data[pos .. pos + rlen]);
        if (reps_raw.len != count * 8) return error.CorruptFields;

        const flds = try self.gpa.alloc(tables_mod.Field, count);
        for (0..count) |i| {
            flds[i] = .{
                .token_idx = @intCast(toks[i]),
                .value_rep = .{ .bits = std.mem.readInt(u64, reps_raw[i * 8 ..][0..8], .little) },
            };
        }
        self.fields = flds;
    }

    fn loadFieldSets(self: *CrateReader, sec: SectionRecord) !void {
        var pos: usize = @intCast(sec.start);
        const count: usize = @intCast(readU64At(self.data, &pos));
        const clen: usize = @intCast(readU64At(self.data, &pos));
        self.fieldset_indices = try ic.decodeInts(self.gpa, self.data[pos .. pos + clen], count);
    }

    fn loadAndReconstructPaths(self: *CrateReader, sec: SectionRecord) !u64 {
        var pos: usize = @intCast(sec.start);
        const count: usize = @intCast(readU64At(self.data, &pos));

        const l1: usize = @intCast(readU64At(self.data, &pos));
        const p_idxs = try ic.decodeInts(self.gpa, self.data[pos .. pos + l1], count);
        pos += l1;

        const l2: usize = @intCast(readU64At(self.data, &pos));
        const p_etoks = try ic.decodeInts(self.gpa, self.data[pos .. pos + l2], count);
        pos += l2;

        const l3: usize = @intCast(readU64At(self.data, &pos));
        const p_jumps = try ic.decodeInts(self.gpa, self.data[pos .. pos + l3], count);

        self.path_strings = try self.gpa.alloc([]const u8, count);
        self.path_parents = try self.gpa.alloc(?u32, count);
        @memset(self.path_parents, null);

        // Iteratively reconstruct full SdfPath strings from OpenUSD jump-encoded tree!
        const Frame = struct {
            entry_pos: usize,
            parent_path_idx: ?u32,
            parent_str: []const u8,
        };
        var stack = std.ArrayListUnmanaged(Frame).empty;
        if (count > 0) {
            try stack.append(self.gpa, .{
                .entry_pos = 0,
                .parent_path_idx = null,
                .parent_str = "",
            });
        }

        var path_hash: u64 = 0xcbf29ce484222325;
        while (stack.items.len > 0) {
            const fr = stack.pop().?;
            const i = fr.entry_pos;
            const pidx: u32 = @intCast(p_idxs[i]);
            const etok = p_etoks[i];
            const jump = p_jumps[i];

            const is_prop = etok < 0;
            const tok_id: usize = @intCast(if (is_prop) -(etok + 1) else etok);
            const elem_str = self.tokens[tok_id];

            var full_str: []const u8 = "/";
            if (pidx != 0) {
                var tmp = std.ArrayListUnmanaged(u8).empty;
                if (fr.parent_str.len > 0 and !std.mem.eql(u8, fr.parent_str, "/")) {
                    try tmp.appendSlice(self.gpa, fr.parent_str);
                }
                try tmp.append(self.gpa, if (is_prop) '.' else '/');
                try tmp.appendSlice(self.gpa, elem_str);
                full_str = tmp.items;
            }

            self.path_strings[pidx] = full_str;
            self.path_parents[pidx] = fr.parent_path_idx;
            path_hash = mixU64(path_hash, std.hash.Wyhash.hash(pidx, full_str));

            // Push sibling first (so child is processed first, preserving tree order)
            if (jump == -2) {
                try stack.append(self.gpa, .{
                    .entry_pos = i + 1,
                    .parent_path_idx = fr.parent_path_idx,
                    .parent_str = fr.parent_str,
                });
            } else if (jump > 0) {
                try stack.append(self.gpa, .{
                    .entry_pos = i + @as(usize, @intCast(jump)),
                    .parent_path_idx = fr.parent_path_idx,
                    .parent_str = fr.parent_str,
                });
                try stack.append(self.gpa, .{
                    .entry_pos = i + 1,
                    .parent_path_idx = pidx,
                    .parent_str = full_str,
                });
            } else if (jump == -1) {
                try stack.append(self.gpa, .{
                    .entry_pos = i + 1,
                    .parent_path_idx = pidx,
                    .parent_str = full_str,
                });
            }
        }
        return path_hash;
    }

    fn loadSpecs(self: *CrateReader, sec: SectionRecord) !void {
        var pos: usize = @intCast(sec.start);
        const count: usize = @intCast(readU64At(self.data, &pos));

        const l1: usize = @intCast(readU64At(self.data, &pos));
        const s_paths = try ic.decodeInts(self.gpa, self.data[pos .. pos + l1], count);
        pos += l1;

        const l2: usize = @intCast(readU64At(self.data, &pos));
        const s_fsets = try ic.decodeInts(self.gpa, self.data[pos .. pos + l2], count);
        pos += l2;

        const l3: usize = @intCast(readU64At(self.data, &pos));
        const s_types = try ic.decodeInts(self.gpa, self.data[pos .. pos + l3], count);

        const sps = try self.gpa.alloc(tables_mod.Spec, count);
        for (0..count) |i| {
            sps[i] = .{
                .path_idx = @intCast(s_paths[i]),
                .fieldset_idx = @intCast(s_fsets[i]),
                .spec_type = @enumFromInt(s_types[i]),
            };
        }
        self.specs = sps;
    }

    fn decodeVec3f(self: *const CrateReader, off: u64) vr.Vec3f {
        var p: usize = @intCast(off);
        return .{
            .x = @bitCast(readU32At(self.data, &p)),
            .y = @bitCast(readU32At(self.data, &p)),
            .z = @bitCast(readU32At(self.data, &p)),
        };
    }

    fn decodeMatrix4d(self: *const CrateReader, off: u64) vr.Matrix4d {
        var p: usize = @intCast(off);
        var m: vr.Matrix4d = undefined;
        for (0..16) |i| {
            m.m[i] = @bitCast(readU64At(self.data, &p));
        }
        return m;
    }

    fn decodeVec3fArray(self: *const CrateReader, off: u64) ![]vr.Vec3f {
        var p: usize = @intCast(off);
        const n: usize = @intCast(readU64At(self.data, &p));
        const clen: usize = @intCast(readU64At(self.data, &p));
        const raw = try ic.lz4Decompress(self.gpa, self.data[p .. p + clen]);
        if (raw.len != n * 12) return error.CorruptVec3fArray;

        const out = try self.gpa.alloc(vr.Vec3f, n);
        for (0..n) |i| {
            out[i] = .{
                .x = @bitCast(std.mem.readInt(u32, raw[i * 12 ..][0..4], .little)),
                .y = @bitCast(std.mem.readInt(u32, raw[i * 12 + 4 ..][0..4], .little)),
                .z = @bitCast(std.mem.readInt(u32, raw[i * 12 + 8 ..][0..4], .little)),
            };
        }
        return out;
    }

    fn decodeIntArray(self: *const CrateReader, off: u64) ![]i32 {
        var p: usize = @intCast(off);
        const n: usize = @intCast(readU64At(self.data, &p));
        const clen: usize = @intCast(readU64At(self.data, &p));
        return try ic.decodeInts(self.gpa, self.data[p .. p + clen], n);
    }

    fn decodeTimeSamplesHash(self: *const CrateReader, off: u64) !struct { count: u64, hash: u64, first_mat: ?vr.Matrix4d } {
        var p: usize = @intCast(off);
        const n: usize = @intCast(readU64At(self.data, &p));
        var h: u64 = 0xcbf29ce484222325;
        for (0..n) |_| {
            h = mixU64(h, readU64At(self.data, &p));
        }
        var first_mat: ?vr.Matrix4d = null;
        for (0..n) |i| {
            const rep = vr.ValueRep{ .bits = readU64At(self.data, &p) };
            h = mixU64(h, rep.bits);
            if (rep.valueType() == .matrix4d_t and !rep.isInlined()) {
                const m = self.decodeMatrix4d(rep.payload());
                if (i == 0) first_mat = m;
                const b: u64 = @bitCast(m.m[12]);
                h = mixU64(h, b);
            }
        }
        return .{ .count = @intCast(n), .hash = h, .first_mat = first_mat };
    }
};

inline fn readU32At(data: []const u8, pos: *usize) u32 {
    const v = std.mem.readInt(u32, data[pos.*..][0..4], .little);
    pos.* += 4;
    return v;
}

inline fn readU64At(data: []const u8, pos: *usize) u64 {
    const v = std.mem.readInt(u64, data[pos.*..][0..8], .little);
    pos.* += 8;
    return v;
}

inline fn mixU64(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}
