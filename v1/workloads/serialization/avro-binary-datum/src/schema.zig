const std = @import("std");
const datum_mod = @import("datum.zig");
const Datum = datum_mod.Datum;

pub const SchemaId = u32;

pub const Field = struct {
    name: []const u8,
    schema: SchemaId,
    default_val: ?Datum = null,
};

pub const RecordDef = struct {
    name: []const u8,
    fields: []Field,
};

pub const EnumDef = struct {
    name: []const u8,
    symbols: [][]const u8,
    default_sym: ?[]const u8 = null,
};

pub const FixedDef = struct {
    name: []const u8,
    size: usize,
};

pub const SchemaNode = union(enum) {
    null_t: void,
    boolean_t: void,
    int_t: void,
    long_t: void,
    float_t: void,
    double_t: void,
    bytes_t: void,
    string_t: void,
    record_t: RecordDef,
    enum_t: EnumDef,
    array_t: SchemaId,
    map_t: SchemaId,
    union_t: []SchemaId,
    fixed_t: FixedDef,
};

pub const NamedEntry = struct {
    name: []const u8,
    id: SchemaId,
};

pub const SchemaRegistry = struct {
    nodes: [256]SchemaNode = undefined,
    node_count: usize = 0,
    named: [64]NamedEntry = undefined,
    named_count: usize = 0,

    pub fn init() SchemaRegistry {
        return .{};
    }

    pub fn addNode(self: *SchemaRegistry, node: SchemaNode) !SchemaId {
        if (self.node_count >= self.nodes.len) return error.TooManySchemas;
        const id: SchemaId = @intCast(self.node_count);
        self.nodes[self.node_count] = node;
        self.node_count += 1;
        return id;
    }

    pub fn get(self: *const SchemaRegistry, id: SchemaId) *const SchemaNode {
        return &self.nodes[id];
    }

    pub fn registerNamed(self: *SchemaRegistry, name: []const u8, id: SchemaId) !void {
        if (self.lookupNamed(name) != null) return error.DuplicateTypeName;
        if (self.named_count >= self.named.len) return error.TooManyNamedTypes;
        self.named[self.named_count] = .{ .name = name, .id = id };
        self.named_count += 1;
    }

    pub fn lookupNamed(self: *const SchemaRegistry, name: []const u8) ?SchemaId {
        for (self.named[0..self.named_count]) |ent| {
            if (std.mem.eql(u8, ent.name, name)) return ent.id;
        }
        return null;
    }

    pub fn fingerprint64(self: *const SchemaRegistry, id: SchemaId) u64 {
        var h = std.hash.Fnv1a_64.init();
        var visited: [256]bool = @splat(false);
        self.hashSchemaRec(id, &h, &visited);
        return h.final();
    }

    fn hashSchemaRec(self: *const SchemaRegistry, id: SchemaId, h: *std.hash.Fnv1a_64, visited: *[256]bool) void {
        const node = &self.nodes[id];
        h.update(&[_]u8{@intFromEnum(std.meta.activeTag(node.*))});
        if (visited[id]) {
            var b: [4]u8 = undefined;
            std.mem.writeInt(u32, &b, id, .little);
            h.update(&b);
            return;
        }
        visited[id] = true;
        switch (node.*) {
            .record_t => |r| {
                h.update(r.name);
                for (r.fields) |f| {
                    h.update(f.name);
                    self.hashSchemaRec(f.schema, h, visited);
                }
            },
            .enum_t => |e| {
                h.update(e.name);
                for (e.symbols) |s| h.update(s);
            },
            .array_t => |el| self.hashSchemaRec(el, h, visited),
            .map_t => |val| self.hashSchemaRec(val, h, visited),
            .union_t => |branches| {
                for (branches) |br| self.hashSchemaRec(br, h, visited);
            },
            .fixed_t => |fx| {
                h.update(fx.name);
                var b: [4]u8 = undefined;
                std.mem.writeInt(u32, &b, @intCast(fx.size), .little);
                h.update(&b);
            },
            else => {},
        }
    }
};

pub const SchemaError = error{
    InvalidSchema,
    UnknownType,
    NestedUnion,
    DuplicateTypeName,
    TooManySchemas,
    TooManyNamedTypes,
    OutOfMemory,
};

fn dupStr(alloc: std.mem.Allocator, s: []const u8) SchemaError![]const u8 {
    const out = alloc.alloc(u8, s.len) catch return error.OutOfMemory;
    @memcpy(out, s);
    return out;
}

fn qualifyName(alloc: std.mem.Allocator, name: []const u8, ns: ?[]const u8) SchemaError![]const u8 {
    if (std.mem.indexOfScalar(u8, name, '.') != null or ns == null or ns.?.len == 0) {
        return dupStr(alloc, name);
    }
    const out = alloc.alloc(u8, ns.?.len + 1 + name.len) catch return error.OutOfMemory;
    @memcpy(out[0..ns.?.len], ns.?);
    out[ns.?.len] = '.';
    @memcpy(out[ns.?.len + 1 ..], name);
    return out;
}

fn parseDefaultDatum(alloc: std.mem.Allocator, reg: *SchemaRegistry, sid: SchemaId, jv: std.json.Value) SchemaError!Datum {
    const node = reg.get(sid).*;
    return switch (node) {
        .null_t => if (jv == .null) Datum{ .null_val = {} } else error.InvalidSchema,
        .boolean_t => if (jv == .bool) Datum{ .boolean = jv.bool } else error.InvalidSchema,
        .int_t => switch (jv) {
            .integer => |iv| Datum{ .int = std.math.cast(i32, iv) orelse return error.InvalidSchema },
            else => error.InvalidSchema,
        },
        .long_t => switch (jv) {
            .integer => |iv| Datum{ .long = iv },
            else => error.InvalidSchema,
        },
        .float_t => switch (jv) {
            .float => |fv| Datum{ .float = @floatCast(fv) },
            .integer => |iv| Datum{ .float = @floatFromInt(iv) },
            else => error.InvalidSchema,
        },
        .double_t => switch (jv) {
            .float => |fv| Datum{ .double = fv },
            .integer => |iv| Datum{ .double = @floatFromInt(iv) },
            else => error.InvalidSchema,
        },
        .string_t => if (jv == .string) Datum{ .string = try dupStr(alloc, jv.string) } else error.InvalidSchema,
        .bytes_t => if (jv == .string) Datum{ .bytes = try dupStr(alloc, jv.string) } else error.InvalidSchema,
        .enum_t => |ed| {
            if (jv != .string) return error.InvalidSchema;
            for (ed.symbols, 0..) |sym, idx| {
                if (std.mem.eql(u8, sym, jv.string)) {
                    return Datum{ .enum_sym = .{ .index = @intCast(idx), .symbol = sym } };
                }
            }
            return error.InvalidSchema;
        },
        .union_t => |branches| {
            if (branches.len == 0) return error.InvalidSchema;
            // Per Avro spec, a union's default value must match the FIRST schema in the union!
            const first_val = try parseDefaultDatum(alloc, reg, branches[0], jv);
            const ptr = alloc.create(Datum) catch return error.OutOfMemory;
            ptr.* = first_val;
            return Datum{ .union_val = .{ .branch = 0, .payload = ptr } };
        },
        .array_t => |el_id| {
            if (jv != .array) return error.InvalidSchema;
            const arr = alloc.alloc(Datum, jv.array.items.len) catch return error.OutOfMemory;
            for (jv.array.items, 0..) |it, idx| {
                arr[idx] = try parseDefaultDatum(alloc, reg, el_id, it);
            }
            return Datum{ .array = arr };
        },
        .map_t => |val_id| {
            if (jv != .object) return error.InvalidSchema;
            const entries = alloc.alloc(datum_mod.MapEntry, jv.object.count()) catch return error.OutOfMemory;
            var it = jv.object.iterator();
            var idx: usize = 0;
            while (it.next()) |kv| : (idx += 1) {
                entries[idx] = .{
                    .key = try dupStr(alloc, kv.key_ptr.*),
                    .val = try parseDefaultDatum(alloc, reg, val_id, kv.value_ptr.*),
                };
            }
            return Datum{ .map = entries };
        },
        else => error.InvalidSchema,
    };
}

fn parsePrimitiveByName(reg: *SchemaRegistry, name: []const u8) !?SchemaId {
    if (std.mem.eql(u8, name, "null")) return try reg.addNode(.{ .null_t = {} });
    if (std.mem.eql(u8, name, "boolean")) return try reg.addNode(.{ .boolean_t = {} });
    if (std.mem.eql(u8, name, "int")) return try reg.addNode(.{ .int_t = {} });
    if (std.mem.eql(u8, name, "long")) return try reg.addNode(.{ .long_t = {} });
    if (std.mem.eql(u8, name, "float")) return try reg.addNode(.{ .float_t = {} });
    if (std.mem.eql(u8, name, "double")) return try reg.addNode(.{ .double_t = {} });
    if (std.mem.eql(u8, name, "bytes")) return try reg.addNode(.{ .bytes_t = {} });
    if (std.mem.eql(u8, name, "string")) return try reg.addNode(.{ .string_t = {} });
    return null;
}

fn parseSchemaValue(alloc: std.mem.Allocator, reg: *SchemaRegistry, jv: std.json.Value, cur_ns: ?[]const u8) SchemaError!SchemaId {
    switch (jv) {
        .string => |s| {
            if (try parsePrimitiveByName(reg, s)) |pid| return pid;
            if (reg.lookupNamed(s)) |nid| return nid;
            if (cur_ns) |ns| {
                const qn = try qualifyName(alloc, s, ns);
                if (reg.lookupNamed(qn)) |nid| return nid;
            }
            return error.UnknownType;
        },
        .array => |arr| {
            if (arr.items.len == 0) return error.InvalidSchema;
            const branches = alloc.alloc(SchemaId, arr.items.len) catch return error.OutOfMemory;
            for (arr.items, 0..) |item, i| {
                const bid = try parseSchemaValue(alloc, reg, item, cur_ns);
                if (reg.get(bid).* == .union_t) return error.NestedUnion;
                branches[i] = bid;
            }
            return try reg.addNode(.{ .union_t = branches });
        },
        .object => |obj| {
            const type_v = obj.get("type") orelse return error.InvalidSchema;
            if (type_v != .string) return error.InvalidSchema;
            const tname = type_v.string;
            if (try parsePrimitiveByName(reg, tname)) |pid| return pid;

            if (std.mem.eql(u8, tname, "record")) {
                const raw_name = (obj.get("name") orelse return error.InvalidSchema);
                if (raw_name != .string) return error.InvalidSchema;
                const ns_val = if (obj.get("namespace")) |nv| (if (nv == .string) nv.string else cur_ns) else cur_ns;
                const full_name = try qualifyName(alloc, raw_name.string, ns_val);

                // Pre-register record ID so recursive self-references inside fields resolve!
                const rec_id = try reg.addNode(.{ .record_t = .{ .name = full_name, .fields = &.{} } });
                try reg.registerNamed(full_name, rec_id);

                const f_val = obj.get("fields") orelse return error.InvalidSchema;
                if (f_val != .array) return error.InvalidSchema;
                const fields = alloc.alloc(Field, f_val.array.items.len) catch return error.OutOfMemory;
                for (f_val.array.items, 0..) |fj, idx| {
                    if (fj != .object) return error.InvalidSchema;
                    const fn_v = fj.object.get("name") orelse return error.InvalidSchema;
                    const ft_v = fj.object.get("type") orelse return error.InvalidSchema;
                    if (fn_v != .string) return error.InvalidSchema;
                    const f_schema = try parseSchemaValue(alloc, reg, ft_v, ns_val);
                    const def_val: ?Datum = if (fj.object.get("default")) |dv|
                        try parseDefaultDatum(alloc, reg, f_schema, dv)
                    else
                        null;
                    fields[idx] = .{
                        .name = try dupStr(alloc, fn_v.string),
                        .schema = f_schema,
                        .default_val = def_val,
                    };
                }
                reg.nodes[rec_id] = .{ .record_t = .{ .name = full_name, .fields = fields } };
                return rec_id;
            } else if (std.mem.eql(u8, tname, "enum")) {
                const raw_name = (obj.get("name") orelse return error.InvalidSchema);
                if (raw_name != .string) return error.InvalidSchema;
                const ns_val = if (obj.get("namespace")) |nv| (if (nv == .string) nv.string else cur_ns) else cur_ns;
                const full_name = try qualifyName(alloc, raw_name.string, ns_val);
                const syms_v = obj.get("symbols") orelse return error.InvalidSchema;
                if (syms_v != .array or syms_v.array.items.len == 0) return error.InvalidSchema;
                const syms = alloc.alloc([]const u8, syms_v.array.items.len) catch return error.OutOfMemory;
                for (syms_v.array.items, 0..) |sv, idx| {
                    if (sv != .string) return error.InvalidSchema;
                    syms[idx] = try dupStr(alloc, sv.string);
                }
                const def_sym: ?[]const u8 = if (obj.get("default")) |dv|
                    (if (dv == .string) try dupStr(alloc, dv.string) else return error.InvalidSchema)
                else
                    null;
                const eid = try reg.addNode(.{ .enum_t = .{
                    .name = full_name,
                    .symbols = syms,
                    .default_sym = def_sym,
                } });
                try reg.registerNamed(full_name, eid);
                return eid;
            } else if (std.mem.eql(u8, tname, "array")) {
                const items_v = obj.get("items") orelse return error.InvalidSchema;
                const item_id = try parseSchemaValue(alloc, reg, items_v, cur_ns);
                return try reg.addNode(.{ .array_t = item_id });
            } else if (std.mem.eql(u8, tname, "map")) {
                const vals_v = obj.get("values") orelse return error.InvalidSchema;
                const val_id = try parseSchemaValue(alloc, reg, vals_v, cur_ns);
                return try reg.addNode(.{ .map_t = val_id });
            } else if (std.mem.eql(u8, tname, "fixed")) {
                const raw_name = (obj.get("name") orelse return error.InvalidSchema);
                const size_v = (obj.get("size") orelse return error.InvalidSchema);
                if (raw_name != .string or size_v != .integer or size_v.integer < 0) return error.InvalidSchema;
                const ns_val = if (obj.get("namespace")) |nv| (if (nv == .string) nv.string else cur_ns) else cur_ns;
                const full_name = try qualifyName(alloc, raw_name.string, ns_val);
                const fid = try reg.addNode(.{ .fixed_t = .{
                    .name = full_name,
                    .size = @intCast(size_v.integer),
                } });
                try reg.registerNamed(full_name, fid);
                return fid;
            }
            return error.UnknownType;
        },
        else => return error.InvalidSchema,
    }
}

pub fn parseSchemaJson(alloc: std.mem.Allocator, reg: *SchemaRegistry, json_src: []const u8) !SchemaId {
    const parsed = try std.json.parseFromSlice(std.json.Value, alloc, json_src, .{});
    return parseSchemaValue(alloc, reg, parsed.value, null);
}
