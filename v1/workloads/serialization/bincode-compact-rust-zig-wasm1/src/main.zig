const std = @import("std");
const bincode = @import("bincode.zig");
const schema = @import("schema.zig");

var arena_storage: [2 * 1024 * 1024]u8 = undefined;
var wire_buf: [512 * 1024]u8 = undefined;

comptime {
    if (!bincode.isContiguousPod(schema.Vec3Pod)) @compileError("Vec3Pod must be contiguous POD");
    if (!bincode.isContiguousPod(schema.TelemetrySamplePod)) @compileError("TelemetrySamplePod must be contiguous POD");
    if (bincode.isContiguousPod(schema.NodeConfig)) @compileError("NodeConfig must not be POD");
}

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9E3779B97F4A7C15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn simdXorFold(bytes: []const u8) u64 {
    const Vec16 = @Vector(16, u8);
    var acc: Vec16 = @splat(0);
    var i: usize = 0;
    while (i + 16 <= bytes.len) : (i += 16) {
        const v: Vec16 = bytes[i..][0..16].*;
        acc ^= v;
    }
    const words: [2]u64 = @bitCast(acc);
    var h = words[0] ^ words[1];
    while (i < bytes.len) : (i += 1) {
        h ^= @as(u64, bytes[i]) << @intCast((i & 7) * 8);
    }
    return h;
}

fn buildEnvelope(alloc: std.mem.Allocator, seed: u64, num_samples: usize, num_events: usize) !schema.FrameEnvelope {
    var rng = seed;

    const samples = try alloc.alloc(schema.TelemetrySamplePod, num_samples);
    for (samples, 0..) |*s, idx| {
        const r = splitmix64(&rng);
        s.* = .{
            .timestamp_ns = 1_734_567_890_000_000_000 + @as(u64, idx) * 1000 + (r & 0xFF),
            .sensor_id = @intCast((idx * 17) ^ (r & 0xFFFF)),
            .flags = @intCast((r >> 16) & 0xFF),
            .readings = .{
                @as(f32, @floatFromInt(@as(i32, @intCast(idx % 97)))) * 0.25,
                @as(f32, @floatFromInt(@as(i32, @intCast((r >> 8) & 0xFF)))) * 0.125,
                -12.5 + @as(f32, @floatFromInt(@as(i32, @intCast(idx & 31)))),
                1.0 + @as(f32, @floatFromInt(@as(i32, @intCast((r >> 24) & 0x3F)))) * 0.5,
            },
        };
    }

    const events = try alloc.alloc(schema.FrameEvent, num_events);
    for (events, 0..) |*ev, idx| {
        const r = splitmix64(&rng);
        switch (idx % 3) {
            0 => {
                ev.* = .{
                    .spawn = .{
                        .entity_id = @intCast(1000 + idx),
                        .archetype = if ((idx & 1) == 0) "telemetry.sensor.v2" else "actuator.servo.pwm",
                        .transform = .{
                            .x = @as(f32, @floatFromInt(@as(i32, @intCast(idx)))) * 1.5,
                            .y = -4.25,
                            .z = @as(f32, @floatFromInt(@as(i32, @intCast(r & 0xFF)))) * 0.1,
                        },
                    },
                };
            },
            1 => {
                const dlen = 8 + (idx % 12);
                const deltas = try alloc.alloc(i32, dlen);
                for (deltas, 0..) |*d, j| {
                    const rv = splitmix64(&rng);
                    d.* = @as(i32, @bitCast(@as(u32, @truncate(rv)))) >> 12;
                    _ = j;
                }
                ev.* = .{
                    .delta_batch = .{
                        .seq_start = 50_000 + @as(u64, idx) * 16,
                        .deltas = deltas,
                    },
                };
            },
            else => {
                const sev: schema.Severity = @enumFromInt(@as(u32, @intCast(idx % 4)));
                ev.* = .{
                    .diagnostic = .{
                        .severity = sev,
                        .message = switch (sev) {
                            .trace => "ring-buffer wrap check",
                            .info => "checkpoint committed",
                            .warn => "latency above p99 target",
                            .critical => "checksum mismatch recovered",
                        },
                        .error_code = if (sev == .critical) -4096 else @intCast(idx * 3),
                    },
                };
            },
        }
    }

    const blob = try alloc.alloc(u8, 1024 + (num_samples & 255));
    for (blob, 0..) |*b, idx| {
        b.* = @truncate(splitmix64(&rng) ^ idx);
    }

    return .{
        .magic = 0x42494E43,
        .sequence = 9001 + seed,
        .region = "us-west-2-edge",
        .config = .{
            .node_id = 0xDEAD_BEEF_0000_0000 | seed,
            .name = "bincode-compact-node",
            .active = (seed & 1) == 1,
            .position = .{ .x = 12.5, .y = -3.75, .z = 99.125 },
            .parent_id = if ((seed & 1) == 0) 42 else null,
        },
        .samples = samples,
        .events = events,
        .raw_blob = blob,
    };
}

fn verifyEnvelopeEqual(a: schema.FrameEnvelope, b: schema.FrameEnvelope) bool {
    if (a.magic != b.magic or a.sequence != b.sequence) return false;
    if (!std.mem.eql(u8, a.region, b.region)) return false;
    if (a.config.node_id != b.config.node_id or a.config.active != b.config.active) return false;
    if (!std.mem.eql(u8, a.config.name, b.config.name)) return false;
    if (a.config.parent_id != b.config.parent_id) return false;
    if (!std.mem.eql(u8, std.mem.asBytes(&a.config.position), std.mem.asBytes(&b.config.position))) return false;
    if (a.samples.len != b.samples.len) return false;
    if (!std.mem.eql(u8, std.mem.sliceAsBytes(a.samples), std.mem.sliceAsBytes(b.samples))) return false;
    if (a.events.len != b.events.len) return false;
    for (a.events, b.events) |ea, eb| {
        if (std.meta.activeTag(ea) != std.meta.activeTag(eb)) return false;
        switch (ea) {
            .spawn => |sa| {
                const sb = eb.spawn;
                if (sa.entity_id != sb.entity_id or !std.mem.eql(u8, sa.archetype, sb.archetype)) return false;
                if (!std.mem.eql(u8, std.mem.asBytes(&sa.transform), std.mem.asBytes(&sb.transform))) return false;
            },
            .delta_batch => |da| {
                const db = eb.delta_batch;
                if (da.seq_start != db.seq_start or !std.mem.eql(i32, da.deltas, db.deltas)) return false;
            },
            .diagnostic => |ga| {
                const gb = eb.diagnostic;
                if (ga.severity != gb.severity or ga.error_code != gb.error_code) return false;
                if (!std.mem.eql(u8, ga.message, gb.message)) return false;
            },
        }
    }
    return std.mem.eql(u8, a.raw_blob, b.raw_blob);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_storage);
    const alloc = fba.allocator();

    var hasher = std.hash.Fnv1a_64.init();
    const modes = [_]bincode.IntEncoding{ .fixint, .varint };

    for (1..4) |corpus_idx| {
        const env = buildEnvelope(alloc, @intCast(corpus_idx), 128 * corpus_idx, 36 * corpus_idx) catch return 0xDEAD0001;

        for (modes) |mode| {
            var writer = bincode.Writer.init(&wire_buf, mode);
            writer.serialize(schema.FrameEnvelope, env) catch return 0xDEAD0002;
            const encoded = writer.written();

            var reader = bincode.Reader.init(encoded, mode);
            const decoded = reader.deserialize(alloc, schema.FrameEnvelope) catch return 0xDEAD0003;
            if (reader.pos != encoded.len) return 0xDEAD0004;
            if (!verifyEnvelopeEqual(env, decoded)) return 0xDEAD0005;

            // Truncated stream rejection check
            if (encoded.len > 8) {
                var bad_reader = bincode.Reader.init(encoded[0 .. encoded.len - 5], mode);
                if (bad_reader.deserialize(alloc, schema.FrameEnvelope)) |_| {
                    return 0xDEAD0006;
                } else |_| {}
            }

            const xx = std.hash.XxHash64.hash(0x12345678, encoded);
            const fold = simdXorFold(encoded);
            hasher.update(std.mem.asBytes(&xx));
            hasher.update(std.mem.asBytes(&fold));
            hasher.update(std.mem.asBytes(&writer.bulk_copy_bytes));
            hasher.update(std.mem.asBytes(&reader.bulk_copy_bytes));
        }
    }

    return hasher.final();
}
