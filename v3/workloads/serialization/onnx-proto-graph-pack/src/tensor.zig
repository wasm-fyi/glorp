const std = @import("std");
const proto = @import("proto.zig");

pub const ALIGNMENT: u64 = 64;

/// A 64-byte-aligned tensor entry packed inside the memory64 raw weight slab
pub const PackedTensorRecord = struct {
    name: []const u8,
    dtype: proto.DataType,
    dims: []const i64,
    slab_offset: u64, // 64-byte aligned offset inside physical slab
    virtual_offset: u64, // Simulated multi-GB memory64 address-space offset (> 4 GiB)
    byte_length: u64,
    xxhash64: u64,
    sha256_prefix: u64,
    use_external_data: bool,
};

/// 64-byte aligned memory64 raw weight slab manager
pub const WeightSlabPacker = struct {
    gpa: std.mem.Allocator,
    slab: []align(64) u8,
    cursor: u64 = 0,
    /// Multi-GB virtual base offset (e.g. 6 GiB) exercising full 64-bit memory64 offset arithmetic
    virtual_base: u64 = 0x0000_0001_8000_0000,
    records: std.ArrayListUnmanaged(PackedTensorRecord) = .empty,
    total_padding_bytes: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, slab_backing: []align(64) u8) WeightSlabPacker {
        return .{
            .gpa = gpa,
            .slab = slab_backing,
            .cursor = 0,
            .virtual_base = 0x0000_0001_8000_0000,
            .records = .empty,
            .total_padding_bytes = 0,
        };
    }

    /// Reserve a 64-byte-aligned region in the memory64 weight slab
    pub fn reserveAligned(self: *WeightSlabPacker, byte_len: usize) !struct { offset: u64, slice: []u8 } {
        const aligned = (self.cursor + (ALIGNMENT - 1)) & ~(ALIGNMENT - 1);
        const pad = aligned - self.cursor;
        if (pad > 0) {
            @memset(self.slab[@intCast(self.cursor)..@intCast(aligned)], 0);
            self.total_padding_bytes += pad;
        }
        const end = aligned + @as(u64, @intCast(byte_len));
        if (end > self.slab.len) return error.WeightSlabOverflow;
        self.cursor = end;
        return .{
            .offset = aligned,
            .slice = self.slab[@intCast(aligned)..@intCast(end)],
        };
    }

    /// Finalize a packed tensor record with SHA-256 + XxHash64 integrity digests
    pub fn commitTensor(
        self: *WeightSlabPacker,
        name: []const u8,
        dtype: proto.DataType,
        dims: []const i64,
        offset: u64,
        data: []const u8,
        use_external: bool,
    ) !PackedTensorRecord {
        std.debug.assert((offset & (ALIGNMENT - 1)) == 0);

        const xxh = std.hash.XxHash64.hash(0x9e3779b97f4a7c15, data);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
        const sha_prefix = std.mem.readInt(u64, digest[0..8], .little);

        const rec = PackedTensorRecord{
            .name = name,
            .dtype = dtype,
            .dims = dims,
            .slab_offset = offset,
            .virtual_offset = self.virtual_base + offset,
            .byte_length = @intCast(data.len),
            .xxhash64 = xxh,
            .sha256_prefix = sha_prefix,
            .use_external_data = use_external,
        };
        try self.records.append(self.gpa, rec);
        return rec;
    }

    pub fn rawSlice(self: *const WeightSlabPacker, offset: u64, len: u64) []const u8 {
        const start: usize = @intCast(offset);
        const end: usize = @intCast(offset + len);
        return self.slab[start..end];
    }

    /// Serialize a TensorProto into the ONNX Protobuf wire format
    pub fn serializeTensorProto(
        self: *const WeightSlabPacker,
        w: *proto.ProtoWriter,
        rec: PackedTensorRecord,
    ) !void {
        // field 1: repeated int64 dims (packed)
        try w.writePackedInt64Field(1, rec.dims);
        // field 2: int32 data_type
        try w.writeInt32Field(2, @intFromEnum(rec.dtype));
        // field 8: string name
        try w.writeStringField(8, rec.name);

        if (rec.use_external_data) {
            // field 14: DataLocation data_location = EXTERNAL (1)
            try w.writeInt32Field(14, @intFromEnum(proto.DataLocation.external));

            // field 13: repeated StringStringEntryProto external_data
            try writeKvEntry(w, 13, "location", "weights_mem64.bin");

            var num_buf: [32]u8 = undefined;
            const off_str = formatU64(&num_buf, rec.slab_offset);
            try writeKvEntry(w, 13, "offset", off_str);

            const len_str = formatU64(&num_buf, rec.byte_length);
            try writeKvEntry(w, 13, "length", len_str);

            const voff_str = formatU64(&num_buf, rec.virtual_offset);
            try writeKvEntry(w, 13, "mem64_vaddr", voff_str);

            const hex_str = formatHex64(&num_buf, rec.sha256_prefix);
            try writeKvEntry(w, 13, "checksum", hex_str);
        } else {
            // field 9: bytes raw_data (inline raw bytes)
            const raw = self.rawSlice(rec.slab_offset, rec.byte_length);
            try w.writeBytesField(9, raw);
        }
    }
};

pub fn writeKvEntry(w: *proto.ProtoWriter, field_num: u32, key: []const u8, val: []const u8) !void {
    var entry = proto.ProtoWriter.init(w.gpa);
    try entry.writeStringField(1, key);
    try entry.writeStringField(2, val);
    try w.writeSubmessage(field_num, &entry);
}

pub fn formatU64(buf: *[32]u8, val_in: u64) []const u8 {
    if (val_in == 0) {
        buf[0] = '0';
        return buf[0..1];
    }
    var v = val_in;
    var i: usize = 32;
    while (v > 0) {
        i -= 1;
        buf[i] = '0' + @as(u8, @intCast(v % 10));
        v /= 10;
    }
    return buf[i..32];
}

pub fn formatHex64(buf: *[32]u8, val: u64) []const u8 {
    const hex = "0123456789abcdef";
    for (0..16) |k| {
        const shift: u6 = @intCast((15 - k) * 4);
        buf[k] = hex[@as(usize, @intCast((val >> shift) & 0xf))];
    }
    return buf[0..16];
}

pub fn parseU64(s: []const u8) !u64 {
    if (s.len == 0) return error.InvalidNumber;
    var acc: u64 = 0;
    for (s) |ch| {
        if (ch < '0' or ch > '9') return error.InvalidNumber;
        acc = acc * 10 + (ch - '0');
    }
    return acc;
}
