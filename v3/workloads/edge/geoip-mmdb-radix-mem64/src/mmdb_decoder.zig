const std = @import("std");
const spec = @import("mmdb_spec.zig");

pub const MmdbError = error{
    MetadataNotFound,
    InvalidMetadata,
    UnsupportedRecordSize,
    CorruptNode,
    CorruptDataSection,
    RecursionLimit,
    OutOfMemory,
};

pub const MmdbReader = struct {
    db: []const u8,
    meta: spec.MmdbMetadata,
    node_byte_size: usize,
    tree_byte_size: usize,
    data_section_offset: usize,
    ipv4_start_node: u32,

    pub fn open(alloc: std.mem.Allocator, db: []const u8) MmdbError!MmdbReader {
        // Scan backward for \xab\xcd\xefMaxMind.com
        const marker = spec.METADATA_MARKER;
        if (db.len < marker.len) return error.MetadataNotFound;
        var pos: usize = db.len - marker.len;
        var meta_off: ?usize = null;
        while (true) {
            if (std.mem.eql(u8, db[pos .. pos + marker.len], marker)) {
                meta_off = pos + marker.len;
                break;
            }
            if (pos == 0) break;
            pos -= 1;
        }
        const m_start = meta_off orelse return error.MetadataNotFound;

        // Temporary reader for metadata section (relative offsets start at m_start)
        var tmp_reader = MmdbReader{
            .db = db,
            .meta = .{
                .node_count = 0,
                .record_size = 24,
                .ip_version = 6,
                .build_epoch = 0,
                .database_type = "",
            },
            .node_byte_size = 0,
            .tree_byte_size = 0,
            .data_section_offset = m_start,
            .ipv4_start_node = 0,
        };

        const decoded_meta = try tmp_reader.decodeAt(alloc, 0, 0);
        const node_count_val = decoded_meta.val.getMapField("node_count") orelse return error.InvalidMetadata;
        const rec_size_val = decoded_meta.val.getMapField("record_size") orelse return error.InvalidMetadata;
        const ip_ver_val = decoded_meta.val.getMapField("ip_version") orelse return error.InvalidMetadata;
        const epoch_val = decoded_meta.val.getMapField("build_epoch") orelse return error.InvalidMetadata;
        const db_type_val = decoded_meta.val.getMapField("database_type") orelse return error.InvalidMetadata;

        const node_count: u32 = switch (node_count_val) {
            .uint32 => |v| v,
            .uint16 => |v| v,
            else => return error.InvalidMetadata,
        };
        const record_size: u16 = switch (rec_size_val) {
            .uint16 => |v| v,
            .uint32 => |v| @intCast(v),
            else => return error.InvalidMetadata,
        };
        if (record_size != 24 and record_size != 28 and record_size != 32) {
            return error.UnsupportedRecordSize;
        }
        const ip_version: u16 = switch (ip_ver_val) {
            .uint16 => |v| v,
            .uint32 => |v| @intCast(v),
            else => return error.InvalidMetadata,
        };
        const build_epoch: u64 = switch (epoch_val) {
            .uint64 => |v| v,
            .uint32 => |v| v,
            else => return error.InvalidMetadata,
        };
        const database_type: []const u8 = switch (db_type_val) {
            .utf8_string => |s| s,
            else => return error.InvalidMetadata,
        };

        const node_byte_size: usize = (@as(usize, record_size) * 2) / 8;
        const tree_byte_size: usize = @as(usize, node_count) * node_byte_size;
        const data_section_offset: usize = tree_byte_size + spec.DATA_SECTION_SEPARATOR_LEN;
        if (data_section_offset > m_start) return error.InvalidMetadata;

        var reader = MmdbReader{
            .db = db,
            .meta = .{
                .node_count = node_count,
                .record_size = record_size,
                .ip_version = ip_version,
                .build_epoch = build_epoch,
                .database_type = database_type,
            },
            .node_byte_size = node_byte_size,
            .tree_byte_size = tree_byte_size,
            .data_section_offset = data_section_offset,
            .ipv4_start_node = 0,
        };

        if (ip_version == 6) {
            // Walk 96 zero bits to find ::/96 start node for IPv4 lookups
            var node: u32 = 0;
            for (0..96) |_| {
                if (node >= node_count) break;
                node = try reader.readNode(node, 0);
            }
            reader.ipv4_start_node = node;
        }

        return reader;
    }

    pub fn readNode(self: *const MmdbReader, node_idx: u32, bit: u1) MmdbError!u32 {
        const off: usize = @as(usize, node_idx) * self.node_byte_size;
        if (off + self.node_byte_size > self.tree_byte_size) return error.CorruptNode;
        const p = self.db[off .. off + self.node_byte_size];

        return switch (self.meta.record_size) {
            24 => if (bit == 0)
                (@as(u32, p[0]) << 16) | (@as(u32, p[1]) << 8) | @as(u32, p[2])
            else
                (@as(u32, p[3]) << 16) | (@as(u32, p[4]) << 8) | @as(u32, p[5]),
            28 => if (bit == 0)
                (@as(u32, p[3] & 0xF0) << 20) | (@as(u32, p[0]) << 16) | (@as(u32, p[1]) << 8) | @as(u32, p[2])
            else
                (@as(u32, p[3] & 0x0F) << 24) | (@as(u32, p[4]) << 16) | (@as(u32, p[5]) << 8) | @as(u32, p[6]),
            32 => if (bit == 0)
                (@as(u32, p[0]) << 24) | (@as(u32, p[1]) << 16) | (@as(u32, p[2]) << 8) | @as(u32, p[3])
            else
                (@as(u32, p[4]) << 24) | (@as(u32, p[5]) << 16) | (@as(u32, p[6]) << 8) | @as(u32, p[7]),
            else => error.UnsupportedRecordSize,
        };
    }

    pub fn lookupIpv4(self: *const MmdbReader, alloc: std.mem.Allocator, ipv4: [4]u8) MmdbError!?spec.MmdbVal {
        var node: u32 = if (self.meta.ip_version == 6) self.ipv4_start_node else 0;
        for (ipv4) |byte| {
            var bit_idx: u3 = 7;
            while (true) {
                if (node >= self.meta.node_count) break;
                const bit: u1 = @intCast((byte >> bit_idx) & 1);
                node = try self.readNode(node, bit);
                if (node >= self.meta.node_count) break;
                if (bit_idx == 0) break;
                bit_idx -= 1;
            }
            if (node >= self.meta.node_count) break;
        }
        if (node == self.meta.node_count) return null;
        if (node < self.meta.node_count) return error.CorruptNode;
        const data_off: usize = @as(usize, node - self.meta.node_count) - spec.DATA_SECTION_SEPARATOR_LEN;
        const res = try self.decodeAt(alloc, data_off, 0);
        return res.val;
    }

    pub fn lookupIpv6(self: *const MmdbReader, alloc: std.mem.Allocator, ipv6: [16]u8) MmdbError!?spec.MmdbVal {
        if (self.meta.ip_version != 6) return null;
        var node: u32 = 0;
        for (ipv6) |byte| {
            var bit_idx: u3 = 7;
            while (true) {
                if (node >= self.meta.node_count) break;
                const bit: u1 = @intCast((byte >> bit_idx) & 1);
                node = try self.readNode(node, bit);
                if (node >= self.meta.node_count) break;
                if (bit_idx == 0) break;
                bit_idx -= 1;
            }
            if (node >= self.meta.node_count) break;
        }
        if (node == self.meta.node_count) return null;
        if (node < self.meta.node_count) return error.CorruptNode;
        const data_off: usize = @as(usize, node - self.meta.node_count) - spec.DATA_SECTION_SEPARATOR_LEN;
        const res = try self.decodeAt(alloc, data_off, 0);
        return res.val;
    }

    const DecodeOut = struct {
        val: spec.MmdbVal,
        next_off: usize,
    };

    fn readUintBE(slice: []const u8) u64 {
        var acc: u64 = 0;
        for (slice) |b| acc = (acc << 8) | @as(u64, b);
        return acc;
    }

    fn readUint128BE(slice: []const u8) u128 {
        var acc: u128 = 0;
        for (slice) |b| acc = (acc << 8) | @as(u128, b);
        return acc;
    }

    pub fn decodeAt(self: *const MmdbReader, alloc: std.mem.Allocator, rel_off: usize, depth: u8) MmdbError!DecodeOut {
        if (depth > 24) return error.RecursionLimit;
        var cur = self.data_section_offset + rel_off;
        if (cur >= self.db.len) return error.CorruptDataSection;

        const ctrl = self.db[cur];
        cur += 1;

        const raw_type: u8 = ctrl >> 5;
        const size_bits: u8 = ctrl & 0x1F;

        if (raw_type == @intFromEnum(spec.DataType.pointer)) {
            const ptr_size: u2 = @intCast((ctrl >> 3) & 0x03);
            const vv: u32 = ctrl & 0x07;
            var target: usize = 0;
            switch (ptr_size) {
                0 => {
                    if (cur >= self.db.len) return error.CorruptDataSection;
                    target = (@as(usize, vv) << 8) | @as(usize, self.db[cur]);
                    cur += 1;
                },
                1 => {
                    if (cur + 1 >= self.db.len) return error.CorruptDataSection;
                    target = ((@as(usize, vv) << 16) | (@as(usize, self.db[cur]) << 8) | @as(usize, self.db[cur + 1])) + 2048;
                    cur += 2;
                },
                2 => {
                    if (cur + 2 >= self.db.len) return error.CorruptDataSection;
                    target = ((@as(usize, vv) << 24) | (@as(usize, self.db[cur]) << 16) | (@as(usize, self.db[cur + 1]) << 8) | @as(usize, self.db[cur + 2])) + 526336;
                    cur += 3;
                },
                3 => {
                    if (cur + 3 >= self.db.len) return error.CorruptDataSection;
                    target = (@as(usize, self.db[cur]) << 24) | (@as(usize, self.db[cur + 1]) << 16) | (@as(usize, self.db[cur + 2]) << 8) | @as(usize, self.db[cur + 3]);
                    cur += 4;
                },
            }
            const pointed = try self.decodeAt(alloc, target, depth + 1);
            return .{ .val = pointed.val, .next_off = cur - self.data_section_offset };
        }

        const dtype_num: u8 = if (raw_type == @intFromEnum(spec.DataType.extended)) blk: {
            if (cur >= self.db.len) return error.CorruptDataSection;
            const ext = self.db[cur];
            cur += 1;
            break :blk ext + 7;
        } else raw_type;

        if (dtype_num > 15) return error.CorruptDataSection;
        const dtype: spec.DataType = @enumFromInt(dtype_num);

        if (dtype == .boolean) {
            return .{
                .val = .{ .boolean = (size_bits != 0) },
                .next_off = cur - self.data_section_offset,
            };
        }

        const payload_size: usize = switch (size_bits) {
            0...28 => size_bits,
            29 => blk: {
                if (cur >= self.db.len) return error.CorruptDataSection;
                const b0 = self.db[cur];
                cur += 1;
                break :blk 29 + @as(usize, b0);
            },
            30 => blk: {
                if (cur + 1 >= self.db.len) return error.CorruptDataSection;
                const v = (@as(usize, self.db[cur]) << 8) | @as(usize, self.db[cur + 1]);
                cur += 2;
                break :blk 285 + v;
            },
            31 => blk: {
                if (cur + 2 >= self.db.len) return error.CorruptDataSection;
                const v = (@as(usize, self.db[cur]) << 16) | (@as(usize, self.db[cur + 1]) << 8) | @as(usize, self.db[cur + 2]);
                cur += 3;
                break :blk 65821 + v;
            },
            else => unreachable,
        };

        var rel = cur - self.data_section_offset;
        switch (dtype) {
            .utf8_string => {
                if (cur + payload_size > self.db.len) return error.CorruptDataSection;
                const s = self.db[cur .. cur + payload_size];
                return .{ .val = .{ .utf8_string = s }, .next_off = rel + payload_size };
            },
            .bytes => {
                if (cur + payload_size > self.db.len) return error.CorruptDataSection;
                const bs = self.db[cur .. cur + payload_size];
                return .{ .val = .{ .bytes = bs }, .next_off = rel + payload_size };
            },
            .double => {
                if (payload_size != 8 or cur + 8 > self.db.len) return error.CorruptDataSection;
                const bits = readUintBE(self.db[cur .. cur + 8]);
                return .{ .val = .{ .double = @bitCast(bits) }, .next_off = rel + 8 };
            },
            .float => {
                if (payload_size != 4 or cur + 4 > self.db.len) return error.CorruptDataSection;
                const bits: u32 = @truncate(readUintBE(self.db[cur .. cur + 4]));
                return .{ .val = .{ .float = @bitCast(bits) }, .next_off = rel + 4 };
            },
            .uint16 => {
                if (payload_size > 2 or cur + payload_size > self.db.len) return error.CorruptDataSection;
                const v: u16 = @truncate(readUintBE(self.db[cur .. cur + payload_size]));
                return .{ .val = .{ .uint16 = v }, .next_off = rel + payload_size };
            },
            .uint32 => {
                if (payload_size > 4 or cur + payload_size > self.db.len) return error.CorruptDataSection;
                const v: u32 = @truncate(readUintBE(self.db[cur .. cur + payload_size]));
                return .{ .val = .{ .uint32 = v }, .next_off = rel + payload_size };
            },
            .int32 => {
                if (payload_size > 4 or cur + payload_size > self.db.len) return error.CorruptDataSection;
                const raw: u32 = @truncate(readUintBE(self.db[cur .. cur + payload_size]));
                return .{ .val = .{ .int32 = @bitCast(raw) }, .next_off = rel + payload_size };
            },
            .uint64 => {
                if (payload_size > 8 or cur + payload_size > self.db.len) return error.CorruptDataSection;
                const v = readUintBE(self.db[cur .. cur + payload_size]);
                return .{ .val = .{ .uint64 = v }, .next_off = rel + payload_size };
            },
            .uint128 => {
                if (payload_size > 16 or cur + payload_size > self.db.len) return error.CorruptDataSection;
                const v = readUint128BE(self.db[cur .. cur + payload_size]);
                return .{ .val = .{ .uint128 = v }, .next_off = rel + payload_size };
            },
            .array => {
                const arr = try alloc.alloc(spec.MmdbVal, payload_size);
                for (0..payload_size) |i| {
                    const elem = try self.decodeAt(alloc, rel, depth + 1);
                    arr[i] = elem.val;
                    rel = elem.next_off;
                }
                return .{ .val = .{ .array = arr }, .next_off = rel };
            },
            .map => {
                const entries = try alloc.alloc(spec.MapEntry, payload_size);
                for (0..payload_size) |i| {
                    const k_out = try self.decodeAt(alloc, rel, depth + 1);
                    const key_str: []const u8 = switch (k_out.val) {
                        .utf8_string => |s| s,
                        else => return error.CorruptDataSection,
                    };
                    const v_out = try self.decodeAt(alloc, k_out.next_off, depth + 1);
                    entries[i] = .{ .key = key_str, .val = v_out.val };
                    rel = v_out.next_off;
                }
                return .{ .val = .{ .map = entries }, .next_off = rel };
            },
            else => return error.CorruptDataSection,
        }
    }
};
