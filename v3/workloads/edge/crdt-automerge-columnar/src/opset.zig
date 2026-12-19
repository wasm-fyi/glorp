const std = @import("std");
const leb = @import("leb128.zig");
const rle = @import("rle.zig");

pub const MAGIC = [4]u8{ 0x85, 0x6f, 0x4a, 0x83 };
pub const CHUNK_DOC: u8 = 0x00;

// Automerge Column IDs (following Automerge columnar binary specification)
pub const COL_OBJ_ACTOR: u32 = 0x01;
pub const COL_OBJ_CTR: u32 = 0x02;
pub const COL_KEY_STR: u32 = 0x13;
pub const COL_ELEM_ACTOR: u32 = 0x21;
pub const COL_ELEM_CTR: u32 = 0x22;
pub const COL_ID_ACTOR: u32 = 0x31;
pub const COL_ID_CTR: u32 = 0x32;
pub const COL_INSERT: u32 = 0x44;
pub const COL_ACTION: u32 = 0x51;
pub const COL_VAL_META: u32 = 0x61;
pub const COL_VAL_RAW: u32 = 0x65;
pub const COL_PRED_COUNT: u32 = 0x71;
pub const COL_PRED_ACTOR: u32 = 0x72;
pub const COL_PRED_CTR: u32 = 0x73;

pub const ActorId = [16]u8;
pub const ChangeHash = [32]u8;

pub const OpId = struct {
    counter: u64,
    actor: u32, // index into ActorTable

    pub const ROOT = OpId{ .counter = 0, .actor = 0 };

    pub fn isRoot(self: OpId) bool {
        return self.counter == 0;
    }

    pub fn eql(self: OpId, other: OpId) bool {
        return self.counter == other.counter and self.actor == other.actor;
    }
};

pub fn compareActorBytes(a: ActorId, b: ActorId) std.math.Order {
    return std.mem.order(u8, &a, &b);
}

pub fn compareOpId(a: OpId, b: OpId, actors: []const ActorId) std.math.Order {
    if (a.counter != b.counter) {
        return std.math.order(a.counter, b.counter);
    }
    if (a.counter == 0) return .eq;
    return compareActorBytes(actors[a.actor], actors[b.actor]);
}

pub const Action = enum(u8) {
    make_map = 0,
    set = 1,
    make_list = 2,
    del = 3,
    make_text = 4,
    inc = 5,
    mark = 6,
};

pub const ScalarTag = enum(u4) {
    null_val = 0,
    bool_false = 1,
    bool_true = 2,
    uint_val = 3,
    int_val = 4,
    f64_val = 5,
    str_val = 6,
    bytes_val = 7,
    counter_val = 8,
    timestamp_val = 9,
};

pub const ScalarValue = union(enum) {
    null_val,
    bool_val: bool,
    uint_val: u64,
    int_val: i64,
    f64_val: f64,
    str_val: []const u8,
    bytes_val: []const u8,
    counter_val: i64,
    timestamp_val: i64,

    pub fn encodeMetaAndRaw(self: ScalarValue, raw: *leb.ByteWriter) !u64 {
        const start = raw.buf.items.len;
        const tag: ScalarTag = switch (self) {
            .null_val => .null_val,
            .bool_val => |b| if (b) .bool_true else .bool_false,
            .uint_val => |u| blk: {
                try raw.writeUleb128(u);
                break :blk .uint_val;
            },
            .int_val => |n| blk: {
                try raw.writeSleb128(n);
                break :blk .int_val;
            },
            .f64_val => |f| blk: {
                try raw.writeU64Le(@bitCast(f));
                break :blk .f64_val;
            },
            .str_val => |s| blk: {
                try raw.writeSlice(s);
                break :blk .str_val;
            },
            .bytes_val => |bs| blk: {
                try raw.writeSlice(bs);
                break :blk .bytes_val;
            },
            .counter_val => |c| blk: {
                try raw.writeSleb128(c);
                break :blk .counter_val;
            },
            .timestamp_val => |ts| blk: {
                try raw.writeSleb128(ts);
                break :blk .timestamp_val;
            },
        };
        const byte_len = raw.buf.items.len - start;
        return (@as(u64, byte_len) << 4) | @as(u64, @intFromEnum(tag));
    }

    pub fn decodeMetaAndRaw(alloc: std.mem.Allocator, meta: u64, raw: *leb.ByteReader) !ScalarValue {
        const tag: ScalarTag = @enumFromInt(@as(u4, @truncate(meta & 0xF)));
        const byte_len: usize = @intCast(meta >> 4);
        const slice = try raw.readSlice(byte_len);
        var sub = leb.ByteReader.init(slice);
        return switch (tag) {
            .null_val => .null_val,
            .bool_false => .{ .bool_val = false },
            .bool_true => .{ .bool_val = true },
            .uint_val => .{ .uint_val = try sub.readUleb128() },
            .int_val => .{ .int_val = try sub.readSleb128() },
            .f64_val => blk: {
                if (slice.len != 8) return leb.CodecError.CorruptColumn;
                const bits = std.mem.readInt(u64, slice[0..8], .little);
                break :blk .{ .f64_val = @bitCast(bits) };
            },
            .str_val => .{ .str_val = try alloc.dupe(u8, slice) },
            .bytes_val => .{ .bytes_val = try alloc.dupe(u8, slice) },
            .counter_val => .{ .counter_val = try sub.readSleb128() },
            .timestamp_val => .{ .timestamp_val = try sub.readSleb128() },
        };
    }
};

pub const Op = struct {
    obj: OpId,
    key_str: ?[]const u8, // null for sequence ops (list/text)
    elem_id: ?OpId,       // non-null for sequence ops (OpId.ROOT = HEAD)
    id: OpId,
    insert: bool,
    action: Action,
    val: ScalarValue,
    preds: []OpId,
    // Computed during merge/materialization
    overwritten: bool = false,
};

pub const ColumnarDoc = struct {
    actors: []ActorId,
    heads: []ChangeHash,
    ops: []Op,
    telemetry_score: f32 = 0.0,
    actor_runs: u64 = 0,
};

/// Encode a ColumnarDoc into Automerge-style RLE-compressed binary chunk in Memory64
pub fn encodeDocument(alloc: std.mem.Allocator, doc: *const ColumnarDoc) !struct { bytes: []u8, col_score: u64, actor_runs: u64 } {
    var col_obj_actor = rle.RleU64Encoder.init(alloc);
    var col_obj_ctr = rle.DeltaRleEncoder.init(alloc);
    var col_key_len = rle.RleU64Encoder.init(alloc);
    var col_key_raw = leb.ByteWriter.init(alloc);
    var col_elem_actor = rle.RleU64Encoder.init(alloc);
    var col_elem_ctr = rle.DeltaRleEncoder.init(alloc);
    var col_id_actor = rle.RleU64Encoder.init(alloc);
    var col_id_ctr = rle.DeltaRleEncoder.init(alloc);
    var col_insert = rle.BoolRleEncoder.init(alloc);
    var col_action = rle.RleU64Encoder.init(alloc);
    var col_val_meta = rle.RleU64Encoder.init(alloc);
    var col_val_raw = leb.ByteWriter.init(alloc);
    var col_pred_cnt = rle.RleU64Encoder.init(alloc);
    var col_pred_actor = rle.RleU64Encoder.init(alloc);
    var col_pred_ctr = rle.DeltaRleEncoder.init(alloc);

    var id_actors_flat = try alloc.alloc(u32, doc.ops.len);

    for (doc.ops, 0..) |op, idx| {
        id_actors_flat[idx] = op.id.actor;
        if (op.obj.isRoot()) {
            try col_obj_actor.append(null);
            try col_obj_ctr.append(null);
        } else {
            try col_obj_actor.append(op.obj.actor);
            try col_obj_ctr.append(@intCast(op.obj.counter));
        }
        if (op.key_str) |ks| {
            try col_key_len.append(ks.len);
            try col_key_raw.writeSlice(ks);
        } else {
            try col_key_len.append(null);
        }
        if (op.elem_id) |eid| {
            if (eid.isRoot()) {
                try col_elem_actor.append(null);
                try col_elem_ctr.append(0);
            } else {
                try col_elem_actor.append(eid.actor);
                try col_elem_ctr.append(@intCast(eid.counter));
            }
        } else {
            try col_elem_actor.append(null);
            try col_elem_ctr.append(null);
        }
        try col_id_actor.append(op.id.actor);
        try col_id_ctr.append(@intCast(op.id.counter));
        try col_insert.append(op.insert);
        try col_action.append(@intFromEnum(op.action));
        const meta = try op.val.encodeMetaAndRaw(&col_val_raw);
        try col_val_meta.append(meta);
        try col_pred_cnt.append(op.preds.len);
        for (op.preds) |p| {
            try col_pred_actor.append(p.actor);
            try col_pred_ctr.append(@intCast(p.counter));
        }
    }

    const actor_runs = rle.simdCountEqualRuns(id_actors_flat);

    // Pack key_str column as (leb len of rle_lens) + rle_lens + raw_bytes
    var key_combined = leb.ByteWriter.init(alloc);
    const key_lens_bytes = try col_key_len.finish();
    try key_combined.writeUleb128(key_lens_bytes.len);
    try key_combined.writeSlice(key_lens_bytes);
    try key_combined.writeSlice(col_key_raw.slice());

    const ColEntry = struct { id: u32, data: []const u8 };
    const cols = [_]ColEntry{
        .{ .id = COL_OBJ_ACTOR, .data = try col_obj_actor.finish() },
        .{ .id = COL_OBJ_CTR, .data = try col_obj_ctr.finish() },
        .{ .id = COL_KEY_STR, .data = key_combined.slice() },
        .{ .id = COL_ELEM_ACTOR, .data = try col_elem_actor.finish() },
        .{ .id = COL_ELEM_CTR, .data = try col_elem_ctr.finish() },
        .{ .id = COL_ID_ACTOR, .data = try col_id_actor.finish() },
        .{ .id = COL_ID_CTR, .data = try col_id_ctr.finish() },
        .{ .id = COL_INSERT, .data = try col_insert.finish() },
        .{ .id = COL_ACTION, .data = try col_action.finish() },
        .{ .id = COL_VAL_META, .data = try col_val_meta.finish() },
        .{ .id = COL_VAL_RAW, .data = col_val_raw.slice() },
        .{ .id = COL_PRED_COUNT, .data = try col_pred_cnt.finish() },
        .{ .id = COL_PRED_ACTOR, .data = try col_pred_actor.finish() },
        .{ .id = COL_PRED_CTR, .data = try col_pred_ctr.finish() },
    };

    // Compute relaxed-SIMD i8x16/i7x16 dot-product checksum across all 14 compressed columns
    var col_score: u64 = 0;
    for (cols) |c| {
        col_score +%= rle.simdColumnScore(c.data);
    }

    // Serialize body
    var body = leb.ByteWriter.init(alloc);
    // Actor table
    try body.writeUleb128(doc.actors.len);
    for (doc.actors) |a| {
        try body.writeUleb128(a.len);
        try body.writeSlice(&a);
    }
    // Heads
    try body.writeUleb128(doc.heads.len);
    for (doc.heads) |hd| {
        try body.writeSlice(&hd);
    }
    // Op count
    try body.writeUleb128(doc.ops.len);
    // Column spec table
    try body.writeUleb128(cols.len);
    for (cols) |c| {
        try body.writeUleb128(c.id);
        try body.writeUleb128(c.data.len);
    }
    // Column payloads
    for (cols) |c| {
        try body.writeSlice(c.data);
    }

    // Build chunk header: MAGIC (4) + SHA256[0..4] (4) + CHUNK_DOC (1) + body_len (uleb) + body
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    sha.update(&[_]u8{CHUNK_DOC});
    var len_w = leb.ByteWriter.init(alloc);
    try len_w.writeUleb128(body.slice().len);
    sha.update(len_w.slice());
    sha.update(body.slice());
    var digest: [32]u8 = undefined;
    sha.final(&digest);

    var out = leb.ByteWriter.init(alloc);
    try out.writeSlice(&MAGIC);
    try out.writeSlice(digest[0..4]);
    try out.writeByte(CHUNK_DOC);
    try out.writeSlice(len_w.slice());
    try out.writeSlice(body.slice());

    return .{
        .bytes = try out.buf.toOwnedSlice(alloc),
        .col_score = col_score,
        .actor_runs = actor_runs,
    };
}

/// Decode an Automerge columnar binary document chunk in Memory64 with SHA-256 checksum verification
pub fn decodeDocument(alloc: std.mem.Allocator, bytes: []const u8) !ColumnarDoc {
    var r = leb.ByteReader.init(bytes);
    const magic = try r.readSlice(4);
    if (!std.mem.eql(u8, magic, &MAGIC)) return leb.CodecError.InvalidMagic;
    const expected_ck = try r.readSlice(4);
    const hashed_start = r.pos;
    const chunk_type = try r.readByte();
    if (chunk_type != CHUNK_DOC) return leb.CodecError.CorruptColumn;
    const body_len: usize = @intCast(try r.readUleb128());
    const body_bytes = try r.readSlice(body_len);

    // Verify SHA-256 chunk checksum
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    sha.update(bytes[hashed_start..r.pos]);
    var digest: [32]u8 = undefined;
    sha.final(&digest);
    if (!std.mem.eql(u8, expected_ck, digest[0..4])) return leb.CodecError.ChecksumMismatch;

    var br = leb.ByteReader.init(body_bytes);
    // Actors
    const num_actors: usize = @intCast(try br.readUleb128());
    var actors = try alloc.alloc(ActorId, num_actors);
    for (0..num_actors) |i| {
        const alen: usize = @intCast(try br.readUleb128());
        if (alen != 16) return leb.CodecError.CorruptColumn;
        const ab = try br.readSlice(16);
        actors[i] = ab[0..16].*;
    }
    // Heads
    const num_heads: usize = @intCast(try br.readUleb128());
    var heads = try alloc.alloc(ChangeHash, num_heads);
    for (0..num_heads) |i| {
        const hb = try br.readSlice(32);
        heads[i] = hb[0..32].*;
    }
    const num_ops: usize = @intCast(try br.readUleb128());
    const num_cols: usize = @intCast(try br.readUleb128());

    const ColSpec = struct { id: u32, len: usize };
    var specs = try alloc.alloc(ColSpec, num_cols);
    for (0..num_cols) |i| {
        specs[i] = .{
            .id = @intCast(try br.readUleb128()),
            .len = @intCast(try br.readUleb128()),
        };
    }

    var slices: [14][]const u8 = @splat(&.{});
    for (specs) |sp| {
        const s = try br.readSlice(sp.len);
        const slot: ?usize = switch (sp.id) {
            COL_OBJ_ACTOR => 0,
            COL_OBJ_CTR => 1,
            COL_KEY_STR => 2,
            COL_ELEM_ACTOR => 3,
            COL_ELEM_CTR => 4,
            COL_ID_ACTOR => 5,
            COL_ID_CTR => 6,
            COL_INSERT => 7,
            COL_ACTION => 8,
            COL_VAL_META => 9,
            COL_VAL_RAW => 10,
            COL_PRED_COUNT => 11,
            COL_PRED_ACTOR => 12,
            COL_PRED_CTR => 13,
            else => null,
        };
        if (slot) |idx| slices[idx] = s;
    }

    const obj_actors = try rle.decodeRleU64(alloc, slices[0], num_ops);
    const obj_ctrs = try rle.decodeDeltaRle(alloc, slices[1], num_ops);

    var kr = leb.ByteReader.init(slices[2]);
    const kl_len: usize = @intCast(try kr.readUleb128());
    const kl_bytes = try kr.readSlice(kl_len);
    const key_lens = try rle.decodeRleU64(alloc, kl_bytes, num_ops);
    const key_raw_bytes = slices[2][kr.pos..];
    var key_raw_r = leb.ByteReader.init(key_raw_bytes);

    const elem_actors = try rle.decodeRleU64(alloc, slices[3], num_ops);
    const elem_ctrs = try rle.decodeDeltaRle(alloc, slices[4], num_ops);
    const id_actors = try rle.decodeRleU64(alloc, slices[5], num_ops);
    const id_ctrs = try rle.decodeDeltaRle(alloc, slices[6], num_ops);
    const inserts = try rle.decodeBoolRle(alloc, slices[7], num_ops);
    const actions = try rle.decodeRleU64(alloc, slices[8], num_ops);
    const val_metas = try rle.decodeRleU64(alloc, slices[9], num_ops);
    var val_raw_r = leb.ByteReader.init(slices[10]);
    const pred_counts = try rle.decodeRleU64(alloc, slices[11], num_ops);
    const pred_actors = try rle.decodeRleU64(alloc, slices[12], num_ops);
    const pred_ctrs = try rle.decodeDeltaRle(alloc, slices[13], num_ops);

    var ops = try alloc.alloc(Op, num_ops);
    var pred_cursor: usize = 0;

    for (0..num_ops) |i| {
        const obj: OpId = if (obj_ctrs[i]) |oc|
            .{ .counter = @intCast(oc), .actor = @intCast(obj_actors[i] orelse 0) }
        else
            OpId.ROOT;

        const key_str: ?[]const u8 = if (key_lens[i]) |kl|
            try alloc.dupe(u8, try key_raw_r.readSlice(@intCast(kl)))
        else
            null;

        const elem_id: ?OpId = if (elem_ctrs[i]) |ec|
            if (ec == 0)
                OpId.ROOT
            else
                .{ .counter = @intCast(ec), .actor = @intCast(elem_actors[i] orelse 0) }
        else
            null;

        const id: OpId = .{
            .counter = @intCast(id_ctrs[i] orelse return leb.CodecError.CorruptColumn),
            .actor = @intCast(id_actors[i] orelse return leb.CodecError.CorruptColumn),
        };

        const action: Action = @enumFromInt(@as(u8, @intCast(actions[i] orelse 0)));
        const val = try ScalarValue.decodeMetaAndRaw(alloc, val_metas[i] orelse 0, &val_raw_r);

        const pc: usize = @intCast(pred_counts[i] orelse 0);
        var preds = try alloc.alloc(OpId, pc);
        for (0..pc) |p| {
            preds[p] = .{
                .counter = @intCast(pred_ctrs[pred_cursor] orelse return leb.CodecError.CorruptColumn),
                .actor = @intCast(pred_actors[pred_cursor] orelse return leb.CodecError.CorruptColumn),
            };
            pred_cursor += 1;
        }

        ops[i] = .{
            .obj = obj,
            .key_str = key_str,
            .elem_id = elem_id,
            .id = id,
            .insert = inserts[i],
            .action = action,
            .val = val,
            .preds = preds,
            .overwritten = false,
        };
    }

    return .{
        .actors = actors,
        .heads = heads,
        .ops = ops,
    };
}
