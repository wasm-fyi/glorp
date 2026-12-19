const std = @import("std");

/// Protobuf v3 wire types (matching ONNX onnx.proto3)
pub const WireType = enum(u3) {
    varint = 0,
    fixed64 = 1,
    len_delim = 2,
    start_group = 3,
    end_group = 4,
    fixed32 = 5,
};

/// ONNX TensorProto.DataType enum values (official onnx.proto3)
pub const DataType = enum(i32) {
    undefined_type = 0,
    float32 = 1,
    uint8 = 2,
    int8 = 3,
    uint16 = 4,
    int16 = 5,
    int32 = 6,
    int64 = 7,
    string = 8,
    boolean = 9,
    float16 = 10,
    float64 = 11,
    uint32 = 12,
    uint64 = 13,
    bfloat16 = 16,

    pub fn byteSize(self: DataType) usize {
        return switch (self) {
            .float32, .int32, .uint32 => 4,
            .float64, .int64, .uint64 => 8,
            .float16, .bfloat16, .int16, .uint16 => 2,
            .int8, .uint8, .boolean => 1,
            else => 0,
        };
    }
};

/// ONNX AttributeProto.AttributeType enum values
pub const AttrType = enum(i32) {
    undefined_type = 0,
    float = 1,
    int = 2,
    string = 3,
    tensor = 4,
    graph = 5,
    floats = 6,
    ints = 7,
    strings = 8,
};

/// ONNX TensorProto.DataLocation
pub const DataLocation = enum(i32) {
    default = 0,
    external = 1,
};

/// Zero-copy / arena-backed Protobuf wire writer
pub const ProtoWriter = struct {
    buf: std.ArrayListUnmanaged(u8) = .empty,
    gpa: std.mem.Allocator,

    pub fn init(gpa: std.mem.Allocator) ProtoWriter {
        return .{ .buf = .empty, .gpa = gpa };
    }

    pub fn reset(self: *ProtoWriter) void {
        self.buf.clearRetainingCapacity();
    }

    pub fn bytes(self: *const ProtoWriter) []const u8 {
        return self.buf.items;
    }

    pub fn writeVarint(self: *ProtoWriter, val_in: u64) !void {
        var v = val_in;
        var tmp: [10]u8 = undefined;
        var n: usize = 0;
        while (v >= 0x80) {
            tmp[n] = @as(u8, @truncate(v)) | 0x80;
            v >>= 7;
            n += 1;
        }
        tmp[n] = @truncate(v);
        n += 1;
        try self.buf.appendSlice(self.gpa, tmp[0..n]);
    }

    pub fn writeSignedVarint(self: *ProtoWriter, v: i64) !void {
        try self.writeVarint(@bitCast(v));
    }

    pub fn writeTag(self: *ProtoWriter, field_num: u32, wire: WireType) !void {
        const tag = (@as(u64, field_num) << 3) | @as(u64, @intFromEnum(wire));
        try self.writeVarint(tag);
    }

    pub fn writeInt64Field(self: *ProtoWriter, field_num: u32, v: i64) !void {
        try self.writeTag(field_num, .varint);
        try self.writeSignedVarint(v);
    }

    pub fn writeInt32Field(self: *ProtoWriter, field_num: u32, v: i32) !void {
        try self.writeTag(field_num, .varint);
        try self.writeSignedVarint(@as(i64, v));
    }

    pub fn writeFloatField(self: *ProtoWriter, field_num: u32, v: f32) !void {
        try self.writeTag(field_num, .fixed32);
        const bits: u32 = @bitCast(v);
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, bits, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    pub fn writeBytesField(self: *ProtoWriter, field_num: u32, data: []const u8) !void {
        try self.writeTag(field_num, .len_delim);
        try self.writeVarint(@intCast(data.len));
        try self.buf.appendSlice(self.gpa, data);
    }

    pub fn writeStringField(self: *ProtoWriter, field_num: u32, s: []const u8) !void {
        try self.writeBytesField(field_num, s);
    }

    pub fn writePackedInt64Field(self: *ProtoWriter, field_num: u32, vals: []const i64) !void {
        if (vals.len == 0) return;
        var scratch = ProtoWriter.init(self.gpa);
        for (vals) |v| {
            try scratch.writeSignedVarint(v);
        }
        try self.writeBytesField(field_num, scratch.bytes());
    }

    pub fn writePackedFloatField(self: *ProtoWriter, field_num: u32, vals: []const f32) !void {
        if (vals.len == 0) return;
        try self.writeTag(field_num, .len_delim);
        try self.writeVarint(@intCast(vals.len * 4));
        for (vals) |v| {
            var b: [4]u8 = undefined;
            std.mem.writeInt(u32, &b, @bitCast(v), .little);
            try self.buf.appendSlice(self.gpa, &b);
        }
    }

    pub fn writeSubmessage(self: *ProtoWriter, field_num: u32, sub: *const ProtoWriter) !void {
        try self.writeBytesField(field_num, sub.bytes());
    }
};

/// Protobuf v3 wire reader
pub const ProtoReader = struct {
    data: []const u8,
    pos: usize = 0,

    pub fn init(data: []const u8) ProtoReader {
        return .{ .data = data, .pos = 0 };
    }

    pub fn eof(self: *const ProtoReader) bool {
        return self.pos >= self.data.len;
    }

    pub fn readVarint(self: *ProtoReader) !u64 {
        var result: u64 = 0;
        var shift: u6 = 0;
        var count: u8 = 0;
        while (self.pos < self.data.len and count < 10) {
            const b = self.data[self.pos];
            self.pos += 1;
            result |= @as(u64, b & 0x7f) << shift;
            if ((b & 0x80) == 0) return result;
            if (shift >= 57) return error.InvalidVarint;
            shift += 7;
            count += 1;
        }
        return error.UnexpectedEof;
    }

    pub fn readSignedVarint(self: *ProtoReader) !i64 {
        return @bitCast(try self.readVarint());
    }

    pub fn readTag(self: *ProtoReader) !struct { field: u32, wire: WireType } {
        const raw = try self.readVarint();
        const wire_bits: u3 = @truncate(raw & 7);
        const field_num: u32 = @truncate(raw >> 3);
        if (field_num == 0) return error.InvalidFieldNumber;
        return .{ .field = field_num, .wire = @enumFromInt(wire_bits) };
    }

    pub fn readFixed32(self: *ProtoReader) !u32 {
        if (self.pos + 4 > self.data.len) return error.UnexpectedEof;
        const v = std.mem.readInt(u32, self.data[self.pos..][0..4], .little);
        self.pos += 4;
        return v;
    }

    pub fn readFloat(self: *ProtoReader) !f32 {
        return @bitCast(try self.readFixed32());
    }

    pub fn readFixed64(self: *ProtoReader) !u64 {
        if (self.pos + 8 > self.data.len) return error.UnexpectedEof;
        const v = std.mem.readInt(u64, self.data[self.pos..][0..8], .little);
        self.pos += 8;
        return v;
    }

    pub fn readBytes(self: *ProtoReader) ![]const u8 {
        const len_u64 = try self.readVarint();
        const len: usize = @intCast(len_u64);
        if (self.pos + len > self.data.len) return error.UnexpectedEof;
        const slice = self.data[self.pos .. self.pos + len];
        self.pos += len;
        return slice;
    }

    pub fn skipField(self: *ProtoReader, wire: WireType) !void {
        switch (wire) {
            .varint => _ = try self.readVarint(),
            .fixed64 => _ = try self.readFixed64(),
            .len_delim => _ = try self.readBytes(),
            .fixed32 => _ = try self.readFixed32(),
            else => return error.UnsupportedWireType,
        }
    }
};
