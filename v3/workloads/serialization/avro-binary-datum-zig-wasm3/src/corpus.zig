const std = @import("std");
const wire = @import("wire.zig");
const schema_mod = @import("schema.zig");
const datum_mod = @import("datum.zig");
const codec = @import("codec.zig");

const Datum = datum_mod.Datum;

pub const TELEMETRY_V1_JSON =
    \\{
    \\  "type": "record",
    \\  "name": "TelemetryBatch",
    \\  "namespace": "io.glorp.avro",
    \\  "fields": [
    \\    { "name": "batch_id", "type": "int" },
    \\    { "name": "trace_id", "type": { "type": "fixed", "name": "TraceId16", "size": 16 } },
    \\    { "name": "severity", "type": { "type": "enum", "name": "Severity", "symbols": ["DEBUG", "INFO", "WARN", "ERROR"] } },
    \\    { "name": "legacy_tag", "type": ["null", "string"] },
    \\    { "name": "events", "type": {
    \\        "type": "array",
    \\        "items": {
    \\          "type": "record",
    \\          "name": "SpanEvent",
    \\          "fields": [
    \\            { "name": "ts_delta", "type": "int" },
    \\            { "name": "latency_ms", "type": "float" },
    \\            { "name": "payload", "type": ["null", "bytes", { "type": "map", "values": "int" }] }
    \\          ]
    \\        }
    \\      }
    \\    },
    \\    { "name": "labels", "type": { "type": "map", "values": "string" } }
    \\  ]
    \\}
;

pub const TELEMETRY_V2_JSON =
    \\{
    \\  "type": "record",
    \\  "name": "TelemetryBatch",
    \\  "namespace": "io.glorp.avro",
    \\  "fields": [
    \\    { "name": "labels", "type": { "type": "map", "values": "string" } },
    \\    { "name": "batch_id", "type": "long" },
    \\    { "name": "schema_rev", "type": "int", "default": 2 },
    \\    { "name": "severity", "type": { "type": "enum", "name": "Severity", "symbols": ["ERROR", "WARN", "INFO", "CRITICAL"], "default": "INFO" } },
    \\    { "name": "trace_id", "type": { "type": "fixed", "name": "TraceId16", "size": 16 } },
    \\    { "name": "events", "type": {
    \\        "type": "array",
    \\        "items": {
    \\          "type": "record",
    \\          "name": "SpanEvent",
    \\          "fields": [
    \\            { "name": "latency_ms", "type": "double" },
    \\            { "name": "ts_delta", "type": "long" },
    \\            { "name": "payload", "type": ["null", "bytes", { "type": "map", "values": "long" }] },
    \\            { "name": "sampled", "type": "boolean", "default": true }
    \\          ]
    \\        }
    \\      }
    \\    }
    \\  ]
    \\}
;

pub const TREE_NODE_JSON =
    \\{
    \\  "type": "record",
    \\  "name": "TreeNode",
    \\  "namespace": "io.glorp.ast",
    \\  "fields": [
    \\    { "name": "id", "type": "long" },
    \\    { "name": "kind", "type": { "type": "enum", "name": "NodeKind", "symbols": ["ROOT", "BRANCH", "LEAF"] } },
    \\    { "name": "label", "type": "string" },
    \\    { "name": "weight", "type": "double" },
    \\    { "name": "attrs", "type": { "type": "map", "values": ["null", "long", "string"] } },
    \\    { "name": "children", "type": { "type": "array", "items": "TreeNode" } }
    \\  ]
    \\}
;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn verifyAvroSpecVectors(alloc: std.mem.Allocator, hasher: *std.hash.Fnv1a_64) bool {
    // 1. Official Avro ZigZag vectors: 0->0, -1->1, 1->2, -2->3, 2147483647->4294967294, -2147483648->4294967295
    if (wire.encodeZigZag32(0) != 0) return false;
    if (wire.encodeZigZag32(-1) != 1) return false;
    if (wire.encodeZigZag32(1) != 2) return false;
    if (wire.encodeZigZag32(-2) != 3) return false;
    if (wire.encodeZigZag32(2147483647) != 4294967294) return false;
    if (wire.encodeZigZag32(-2147483648) != 4294967295) return false;

    const test_i64 = [_]i64{ 0, -1, 1, -2, 2, -64, 64, -8192, 8192, std.math.minInt(i64), std.math.maxInt(i64) };
    var wbuf: [64]u8 = undefined;
    for (test_i64) |val| {
        var w = wire.Writer.init(&wbuf);
        w.writeLong(val) catch return false;
        var r = wire.Reader.init(w.written());
        const got = r.readLong() catch return false;
        if (got != val or r.remaining() != 0) return false;
        hasher.update(w.written());
    }

    // 2. Avro spec string "foo" -> [0x06, 0x66, 0x6f, 0x6f]
    var reg = schema_mod.SchemaRegistry.init();
    const str_id = schema_mod.parseSchemaJson(alloc, &reg, "\"string\"") catch return false;
    var sw = wire.Writer.init(&wbuf);
    codec.encodeDatum(&sw, &reg, str_id, .{ .string = "foo" }, false) catch return false;
    if (!std.mem.eql(u8, sw.written(), &[_]u8{ 0x06, 0x66, 0x6f, 0x6f })) return false;

    // 3. Avro spec union ["null", "string"] with "a" -> [0x02, 0x02, 0x61]
    const union_id = schema_mod.parseSchemaJson(alloc, &reg, "[\"null\", \"string\"]") catch return false;
    const inner_str = alloc.create(Datum) catch return false;
    inner_str.* = .{ .string = "a" };
    var uw = wire.Writer.init(&wbuf);
    codec.encodeDatum(&uw, &reg, union_id, .{ .union_val = .{ .branch = 1, .payload = inner_str } }, false) catch return false;
    if (!std.mem.eql(u8, uw.written(), &[_]u8{ 0x02, 0x02, 0x61 })) return false;

    // 4. Reject nested direct union
    if (schema_mod.parseSchemaJson(alloc, &reg, "[\"null\", [\"int\", \"string\"]]")) |_| {
        return false;
    } else |_| {}

    return true;
}

pub fn buildTelemetryBatchV1(alloc: std.mem.Allocator, seed: u64) !Datum {
    var rng = seed;
    const sev_syms = [_][]const u8{ "DEBUG", "INFO", "WARN", "ERROR" };
    const sev_idx: u32 = @intCast(splitmix64(&rng) % 4);

    const trace = try alloc.alloc(u8, 16);
    for (0..16) |i| trace[i] = @truncate(splitmix64(&rng) >> 8);

    const leg_ptr = try alloc.create(Datum);
    const has_tag = (splitmix64(&rng) & 1) == 0;
    leg_ptr.* = if (has_tag) .{ .string = try std.fmt.allocPrint(alloc, "tag-{x}", .{@as(u32, @truncate(splitmix64(&rng)))}) } else .{ .null_val = {} };

    const nevents: usize = 4 + @as(usize, @truncate(splitmix64(&rng) % 5));
    const events = try alloc.alloc(Datum, nevents);
    for (0..nevents) |ei| {
        const pay_ptr = try alloc.create(Datum);
        const branch: u32 = @intCast(splitmix64(&rng) % 3);
        switch (branch) {
            0 => pay_ptr.* = .{ .null_val = {} },
            1 => {
                const raw = try alloc.alloc(u8, 12);
                for (0..12) |k| raw[k] = @truncate(splitmix64(&rng));
                pay_ptr.* = .{ .bytes = raw };
            },
            else => {
                const mp = try alloc.alloc(datum_mod.MapEntry, 3);
                mp[0] = .{ .key = "cpu", .val = .{ .int = @intCast(@as(i64, @intCast(splitmix64(&rng) % 1000)) - 250) } };
                mp[1] = .{ .key = "mem", .val = .{ .int = @intCast(splitmix64(&rng) % 65536) } };
                mp[2] = .{ .key = "err", .val = .{ .int = @intCast(@as(i64, @intCast(splitmix64(&rng) % 100)) - 50) } };
                pay_ptr.* = .{ .map = mp };
            },
        }
        const ef = try alloc.alloc(Datum, 3);
        ef[0] = .{ .int = @intCast(@as(i64, @intCast(splitmix64(&rng) % 20000)) - 5000) };
        ef[1] = .{ .float = @as(f32, @floatFromInt(splitmix64(&rng) % 5000)) / 13.5 };
        ef[2] = .{ .union_val = .{ .branch = branch, .payload = pay_ptr } };
        events[ei] = .{ .record = ef };
    }

    const labels = try alloc.alloc(datum_mod.MapEntry, 3);
    labels[0] = .{ .key = "env", .val = .{ .string = "prod" } };
    labels[1] = .{ .key = "region", .val = .{ .string = "us-east-1" } };
    labels[2] = .{ .key = "tier", .val = .{ .string = try std.fmt.allocPrint(alloc, "t{d}", .{eiMod(seed)}) } };

    const rec = try alloc.alloc(Datum, 6);
    rec[0] = .{ .int = @intCast(@as(i64, @intCast(splitmix64(&rng) % 100000)) - 20000) };
    rec[1] = .{ .fixed = trace };
    rec[2] = .{ .enum_sym = .{ .index = sev_idx, .symbol = sev_syms[sev_idx] } };
    rec[3] = .{ .union_val = .{ .branch = if (has_tag) 1 else 0, .payload = leg_ptr } };
    rec[4] = .{ .array = events };
    rec[5] = .{ .map = labels };
    return Datum{ .record = rec };
}

fn eiMod(v: u64) u64 {
    return (v ^ (v >> 17)) % 9;
}

pub fn buildRecursiveTree(alloc: std.mem.Allocator, seed: *u64, depth: usize, max_depth: usize) !Datum {
    const kinds = [_][]const u8{ "ROOT", "BRANCH", "LEAF" };
    const kind_idx: u32 = if (depth == 0) 0 else if (depth >= max_depth) 2 else 1;
    const id_v: i64 = @bitCast(splitmix64(seed) & 0x0FFF_FFFF_FFFF_FFFF);
    const label = try std.fmt.allocPrint(alloc, "node_{d}_{x}", .{ depth, @as(u16, @truncate(splitmix64(seed))) });
    const weight: f64 = @as(f64, @floatFromInt(splitmix64(seed) % 10000)) / 128.0;

    const attrs = try alloc.alloc(datum_mod.MapEntry, 2);
    const p0 = try alloc.create(Datum);
    p0.* = .{ .long = @intCast(depth * 100 + 7) };
    attrs[0] = .{ .key = "rank", .val = .{ .union_val = .{ .branch = 1, .payload = p0 } } };
    const p1 = try alloc.create(Datum);
    p1.* = .{ .string = if ((depth & 1) == 0) "even" else "odd" };
    attrs[1] = .{ .key = "parity", .val = .{ .union_val = .{ .branch = 2, .payload = p1 } } };

    const nchild: usize = if (depth >= max_depth) 0 else 2;
    const children = try alloc.alloc(Datum, nchild);
    for (0..nchild) |ci| {
        children[ci] = try buildRecursiveTree(alloc, seed, depth + 1, max_depth);
    }

    const rec = try alloc.alloc(Datum, 6);
    rec[0] = .{ .long = id_v };
    rec[1] = .{ .enum_sym = .{ .index = kind_idx, .symbol = kinds[kind_idx] } };
    rec[2] = .{ .string = label };
    rec[3] = .{ .double = weight };
    rec[4] = .{ .map = attrs };
    rec[5] = .{ .array = children };
    return Datum{ .record = rec };
}
