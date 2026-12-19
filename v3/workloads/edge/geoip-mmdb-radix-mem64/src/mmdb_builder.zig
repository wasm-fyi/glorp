const std = @import("std");
const spec = @import("mmdb_spec.zig");

const MAX_NODES: usize = 8192;

const RadixNode = struct {
    left: u32 = 0, // 0 = unset (will be set to node_count)
    right: u32 = 0,
    left_is_data: bool = false,
    right_is_data: bool = false,
};

pub const MmdbBuilder = struct {
    nodes: []RadixNode,
    node_count: u32,
    data_buf: std.ArrayList(u8),
    alloc: std.mem.Allocator,
    key_cache: std.StringHashMap(u32), // key string -> data section offset for pointer dedup

    pub fn init(alloc: std.mem.Allocator) !MmdbBuilder {
        const nodes = try alloc.alloc(RadixNode, MAX_NODES);
        nodes[0] = .{};
        return .{
            .nodes = nodes,
            .node_count = 1,
            .data_buf = .empty,
            .alloc = alloc,
            .key_cache = std.StringHashMap(u32).init(alloc),
        };
    }

    fn writeControlAndSize(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dtype: spec.DataType, size: usize) !void {
        const dnum: u8 = @intFromEnum(dtype);
        const is_ext = dnum > 7;
        const top_type: u8 = if (is_ext) 0 else dnum;

        if (size < 29) {
            try buf.append(alloc, (top_type << 5) | @as(u8, @intCast(size)));
            if (is_ext) try buf.append(alloc, dnum - 7);
        } else if (size < 285) {
            try buf.append(alloc, (top_type << 5) | 29);
            if (is_ext) try buf.append(alloc, dnum - 7);
            try buf.append(alloc, @intCast(size - 29));
        } else {
            try buf.append(alloc, (top_type << 5) | 30);
            if (is_ext) try buf.append(alloc, dnum - 7);
            const rem = size - 285;
            try buf.append(alloc, @intCast((rem >> 8) & 0xFF));
            try buf.append(alloc, @intCast(rem & 0xFF));
        }
    }

    pub fn writePointer(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, offset: usize) !void {
        if (offset < 2048) {
            const ctrl: u8 = (1 << 5) | (0 << 3) | @as(u8, @intCast((offset >> 8) & 0x07));
            try buf.append(alloc, ctrl);
            try buf.append(alloc, @intCast(offset & 0xFF));
        } else if (offset < 526336) {
            const adj = offset - 2048;
            const ctrl: u8 = (1 << 5) | (1 << 3) | @as(u8, @intCast((adj >> 16) & 0x07));
            try buf.append(alloc, ctrl);
            try buf.append(alloc, @intCast((adj >> 8) & 0xFF));
            try buf.append(alloc, @intCast(adj & 0xFF));
        } else {
            const ctrl: u8 = (1 << 5) | (3 << 3);
            try buf.append(alloc, ctrl);
            try buf.append(alloc, @intCast((offset >> 24) & 0xFF));
            try buf.append(alloc, @intCast((offset >> 16) & 0xFF));
            try buf.append(alloc, @intCast((offset >> 8) & 0xFF));
            try buf.append(alloc, @intCast(offset & 0xFF));
        }
    }

    pub fn writeString(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, s: []const u8) !void {
        try writeControlAndSize(buf, alloc, .utf8_string, s.len);
        try buf.appendSlice(alloc, s);
    }

    pub fn writeKeyOrPtr(self: *MmdbBuilder, key: []const u8) !void {
        if (self.key_cache.get(key)) |off| {
            try writePointer(&self.data_buf, self.alloc, off);
        } else {
            const off: u32 = @intCast(self.data_buf.items.len);
            try writeString(&self.data_buf, self.alloc, key);
            try self.key_cache.put(key, off);
        }
    }

    pub fn writeUintBE(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dtype: spec.DataType, val: u128) !void {
        var tmp: [16]u8 = undefined;
        var len: usize = 0;
        var v = val;
        while (v > 0) {
            tmp[15 - len] = @truncate(v & 0xFF);
            v >>= 8;
            len += 1;
        }
        try writeControlAndSize(buf, alloc, dtype, len);
        if (len > 0) {
            try buf.appendSlice(alloc, tmp[16 - len .. 16]);
        }
    }

    pub fn writeDouble(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, d: f64) !void {
        try writeControlAndSize(buf, alloc, .double, 8);
        const bits: u64 = @bitCast(d);
        var i: u6 = 56;
        while (true) {
            try buf.append(alloc, @truncate(bits >> i));
            if (i == 0) break;
            i -= 8;
        }
    }

    pub fn writeBoolean(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, b: bool) !void {
        const dnum: u8 = @intFromEnum(spec.DataType.boolean); // 14 (extended)
        try buf.append(alloc, if (b) 1 else 0);
        try buf.append(alloc, dnum - 7);
    }

    pub fn writeMapHeader(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, count: usize) !void {
        try writeControlAndSize(buf, alloc, .map, count);
    }

    pub fn writeArrayHeader(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, count: usize) !void {
        try writeControlAndSize(buf, alloc, .array, count);
    }

    pub fn insertPrefix(self: *MmdbBuilder, addr_bits: []const u8, prefix_len: usize, data_offset: u32) !void {
        var cur: u32 = 0;
        var bit_pos: usize = 0;
        while (bit_pos + 1 < prefix_len) : (bit_pos += 1) {
            const byte = addr_bits[bit_pos >> 3];
            const shift: u3 = @intCast(7 - (bit_pos & 7));
            const bit: u1 = @intCast((byte >> shift) & 1);
            if (bit == 0) {
                if (self.nodes[cur].left == 0 or self.nodes[cur].left_is_data) {
                    if (self.node_count >= MAX_NODES) return error.OutOfMemory;
                    const nid = self.node_count;
                    self.node_count += 1;
                    self.nodes[nid] = .{};
                    self.nodes[cur].left = nid;
                    self.nodes[cur].left_is_data = false;
                }
                cur = self.nodes[cur].left;
            } else {
                if (self.nodes[cur].right == 0 or self.nodes[cur].right_is_data) {
                    if (self.node_count >= MAX_NODES) return error.OutOfMemory;
                    const nid = self.node_count;
                    self.node_count += 1;
                    self.nodes[nid] = .{};
                    self.nodes[cur].right = nid;
                    self.nodes[cur].right_is_data = false;
                }
                cur = self.nodes[cur].right;
            }
        }
        const byte = addr_bits[bit_pos >> 3];
        const shift: u3 = @intCast(7 - (bit_pos & 7));
        const last_bit: u1 = @intCast((byte >> shift) & 1);
        if (last_bit == 0) {
            self.nodes[cur].left = data_offset;
            self.nodes[cur].left_is_data = true;
        } else {
            self.nodes[cur].right = data_offset;
            self.nodes[cur].right_is_data = true;
        }
    }

    pub fn addGeoRecord(
        self: *MmdbBuilder,
        iso_code: []const u8,
        city_name: []const u8,
        asn: u32,
        tenant_id_128: u128,
        lat: f64,
        lon: f64,
        anycast: bool,
        country_ptr_cache: *std.StringHashMap(u32),
    ) !u32 {
        // Create shared country sub-map once per ISO code, then reference via MMDB Pointer!
        const country_off: u32 = if (country_ptr_cache.get(iso_code)) |existing|
            existing
        else blk: {
            const c_off: u32 = @intCast(self.data_buf.items.len);
            try writeMapHeader(&self.data_buf, self.alloc, 2);
            try self.writeKeyOrPtr("iso_code");
            try writeString(&self.data_buf, self.alloc, iso_code);
            try self.writeKeyOrPtr("is_eu");
            try writeBoolean(&self.data_buf, self.alloc, std.mem.eql(u8, iso_code, "DE") or std.mem.eql(u8, iso_code, "FR") or std.mem.eql(u8, iso_code, "NL"));
            try country_ptr_cache.put(iso_code, c_off);
            break :blk c_off;
        };

        const rec_off: u32 = @intCast(self.data_buf.items.len);
        try writeMapHeader(&self.data_buf, self.alloc, 6);

        try self.writeKeyOrPtr("country");
        try writePointer(&self.data_buf, self.alloc, country_off);

        try self.writeKeyOrPtr("city");
        try writeString(&self.data_buf, self.alloc, city_name);

        try self.writeKeyOrPtr("asn");
        try writeUintBE(&self.data_buf, self.alloc, .uint32, asn);

        try self.writeKeyOrPtr("edge_id");
        try writeUintBE(&self.data_buf, self.alloc, .uint128, tenant_id_128);

        try self.writeKeyOrPtr("coords");
        try writeArrayHeader(&self.data_buf, self.alloc, 2);
        try writeDouble(&self.data_buf, self.alloc, lat);
        try writeDouble(&self.data_buf, self.alloc, lon);

        try self.writeKeyOrPtr("anycast");
        try writeBoolean(&self.data_buf, self.alloc, anycast);

        return rec_off;
    }

    pub fn serialize(self: *const MmdbBuilder, record_size: u16, ip_version: u16, db_type: []const u8) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        const nc = self.node_count;

        // 1. Write binary search tree nodes in 24, 28, or 32-bit record format
        for (0..nc) |idx| {
            const n = self.nodes[idx];
            const left_val: u32 = if (n.left_is_data)
                nc + @as(u32, @intCast(spec.DATA_SECTION_SEPARATOR_LEN)) + n.left
            else if (n.left == 0)
                nc
            else
                n.left;

            const right_val: u32 = if (n.right_is_data)
                nc + @as(u32, @intCast(spec.DATA_SECTION_SEPARATOR_LEN)) + n.right
            else if (n.right == 0)
                nc
            else
                n.right;

            switch (record_size) {
                24 => {
                    try out.append(self.alloc, @truncate(left_val >> 16));
                    try out.append(self.alloc, @truncate(left_val >> 8));
                    try out.append(self.alloc, @truncate(left_val));
                    try out.append(self.alloc, @truncate(right_val >> 16));
                    try out.append(self.alloc, @truncate(right_val >> 8));
                    try out.append(self.alloc, @truncate(right_val));
                },
                28 => {
                    try out.append(self.alloc, @truncate(left_val >> 16));
                    try out.append(self.alloc, @truncate(left_val >> 8));
                    try out.append(self.alloc, @truncate(left_val));
                    const mid: u8 = @as(u8, @truncate((left_val >> 20) & 0xF0)) | @as(u8, @truncate((right_val >> 24) & 0x0F));
                    try out.append(self.alloc, mid);
                    try out.append(self.alloc, @truncate(right_val >> 16));
                    try out.append(self.alloc, @truncate(right_val >> 8));
                    try out.append(self.alloc, @truncate(right_val));
                },
                32 => {
                    try out.append(self.alloc, @truncate(left_val >> 24));
                    try out.append(self.alloc, @truncate(left_val >> 16));
                    try out.append(self.alloc, @truncate(left_val >> 8));
                    try out.append(self.alloc, @truncate(left_val));
                    try out.append(self.alloc, @truncate(right_val >> 24));
                    try out.append(self.alloc, @truncate(right_val >> 16));
                    try out.append(self.alloc, @truncate(right_val >> 8));
                    try out.append(self.alloc, @truncate(right_val));
                },
                else => return error.InvalidArgument,
            }
        }

        // 2. 16-byte zero separator
        try out.appendNTimes(self.alloc, 0, spec.DATA_SECTION_SEPARATOR_LEN);

        // 3. Data section
        try out.appendSlice(self.alloc, self.data_buf.items);

        // 4. Metadata marker + Metadata map
        try out.appendSlice(self.alloc, spec.METADATA_MARKER);
        try writeMapHeader(&out, self.alloc, 5);

        try writeString(&out, self.alloc, "node_count");
        try writeUintBE(&out, self.alloc, .uint32, nc);

        try writeString(&out, self.alloc, "record_size");
        try writeUintBE(&out, self.alloc, .uint16, record_size);

        try writeString(&out, self.alloc, "ip_version");
        try writeUintBE(&out, self.alloc, .uint16, ip_version);

        try writeString(&out, self.alloc, "build_epoch");
        try writeUintBE(&out, self.alloc, .uint64, 1797659063);

        try writeString(&out, self.alloc, "database_type");
        try writeString(&out, self.alloc, db_type);

        return out.items;
    }
};
