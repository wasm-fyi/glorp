const std = @import("std");
const cap = @import("capsule.zig");

const Vec3 = cap.Vec3;
const Capsule = cap.Capsule;

var heap_buf: [256 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randFloat(state: *u64, lo: f64, hi: f64) f64 {
    const u = splitmix64(state) >> 11;
    const f = @as(f64, @floatFromInt(u)) * (1.0 / 9007199254740992.0);
    return lo + f * (hi - lo);
}

fn fnv1a64U64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) {
        h ^= (v >> s) & 0xff;
        h *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return h;
}

fn quantize(v: f64, scale: f64) u64 {
    const q: i64 = @intFromFloat(@round(v * scale));
    return @bitCast(q);
}

fn verifyKats(checksum: *u64) bool {
    // KAT 1: Skew perpendicular segments (closest points at midpoints (0,0,2) and (0,0,0), dist = 2.0)
    const a1 = Capsule{
        .p0 = .{ .x = -3.0, .y = 0.0, .z = 2.0 },
        .p1 = .{ .x = 3.0, .y = 0.0, .z = 2.0 },
        .v0 = .{ .x = 0, .y = 0, .z = 0 },
        .v1 = .{ .x = 0, .y = 0, .z = 0 },
        .radius = 0.5,
    };
    const b1 = Capsule{
        .p0 = .{ .x = 0.0, .y = -4.0, .z = 0.0 },
        .p1 = .{ .x = 0.0, .y = 4.0, .z = 0.0 },
        .v0 = .{ .x = 0, .y = 0, .z = 0 },
        .v1 = .{ .x = 0, .y = 0, .z = 0 },
        .radius = 0.75,
    };
    const c1 = cap.collideCapsules(a1, b1);
    if (@abs(c1.segment_dist - 2.0) > 1e-10) return false;
    if (@abs(c1.signed_dist - 0.75) > 1e-10 or c1.colliding) return false;
    if (@abs(c1.t1 - 0.5) > 1e-10 or @abs(c1.t2 - 0.5) > 1e-10) return false;
    if (@abs(c1.normal.z - 1.0) > 1e-10) return false;

    // KAT 2: Endpoint-to-endpoint clamping (3-4-5 triangle -> dist = 5.0)
    const a2 = Capsule{
        .p0 = .{ .x = -5.0, .y = 0.0, .z = 0.0 },
        .p1 = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
        .v0 = .{ .x = 0, .y = 0, .z = 0 },
        .v1 = .{ .x = 0, .y = 0, .z = 0 },
        .radius = 3.0,
    };
    const b2 = Capsule{
        .p0 = .{ .x = 3.0, .y = 4.0, .z = 0.0 },
        .p1 = .{ .x = 8.0, .y = 4.0, .z = 0.0 },
        .v0 = .{ .x = 0, .y = 0, .z = 0 },
        .v1 = .{ .x = 0, .y = 0, .z = 0 },
        .radius = 2.5,
    };
    const c2 = cap.collideCapsules(a2, b2);
    if (@abs(c2.segment_dist - 5.0) > 1e-10) return false;
    if (!c2.colliding or @abs(c2.signed_dist + 0.5) > 1e-10) return false;
    if (@abs(c2.t1 - 1.0) > 1e-10 or @abs(c2.t2 - 0.0) > 1e-10) return false;

    // KAT 3: Parallel offset segments + degenerate point sphere
    const a3 = Capsule{
        .p0 = .{ .x = 1.0, .y = 2.0, .z = 3.0 },
        .p1 = .{ .x = 1.0, .y = 2.0, .z = 3.0 },
        .v0 = .{ .x = 0, .y = 0, .z = 0 },
        .v1 = .{ .x = 0, .y = 0, .z = 0 },
        .radius = 0.5,
    };
    const b3 = Capsule{
        .p0 = .{ .x = 1.0, .y = 5.0, .z = 0.0 },
        .p1 = .{ .x = 1.0, .y = 5.0, .z = 10.0 },
        .v0 = .{ .x = 0, .y = 0, .z = 0 },
        .v1 = .{ .x = 0, .y = 0, .z = 0 },
        .radius = 1.0,
    };
    const c3 = cap.collideCapsules(a3, b3);
    if (@abs(c3.segment_dist - 3.0) > 1e-10 or @abs(c3.t2 - 0.3) > 1e-10) return false;

    checksum.* = fnv1a64U64(checksum.*, quantize(c1.segment_dist, 1e6));
    checksum.* = fnv1a64U64(checksum.*, quantize(c2.signed_dist, 1e6));
    checksum.* = fnv1a64U64(checksum.*, quantize(c3.t2, 1e6));
    return true;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var checksum: u64 = 14695981039346656037;
    if (!verifyKats(&checksum)) {
        return 0xDEAD0001;
    }

    const n_capsules: usize = 64;
    const capsules = alloc.alloc(Capsule, n_capsules) catch return 0xDEAD0002;

    var rng: u64 = 0x51a7c45e90123457;
    for (0..n_capsules) |i| {
        const cx = randFloat(&rng, -12.0, 12.0);
        const cy = randFloat(&rng, -12.0, 12.0);
        const cz = randFloat(&rng, -12.0, 12.0);
        const hx = randFloat(&rng, -2.5, 2.5);
        const hy = randFloat(&rng, -2.5, 2.5);
        const hz = randFloat(&rng, -2.5, 2.5);
        const vx = randFloat(&rng, -1.5, 1.5);
        const vy = randFloat(&rng, -1.5, 1.5);
        const vz = randFloat(&rng, -1.5, 1.5);
        const avx = randFloat(&rng, -0.4, 0.4);
        const avy = randFloat(&rng, -0.4, 0.4);
        const avz = randFloat(&rng, -0.4, 0.4);

        capsules[i] = .{
            .p0 = .{ .x = cx - hx, .y = cy - hy, .z = cz - hz },
            .p1 = .{ .x = cx + hx, .y = cy + hy, .z = cz + hz },
            .v0 = .{ .x = vx - avx, .y = vy - avy, .z = vz - avz },
            .v1 = .{ .x = vx + avx, .y = vy + avy, .z = vz + avz },
            .radius = randFloat(&rng, 0.2, 0.9),
        };
    }

    var total_collisions: u64 = 0;
    const n_frames: usize = 12;
    const dt: f64 = 0.05;

    for (0..n_frames) |frame| {
        const t = @as(f64, @floatFromInt(frame)) * dt;
        var frame_hits: u64 = 0;

        for (0..n_capsules) |i| {
            const ci = capsules[i].atTime(t);
            var j: usize = i + 1;
            while (j < n_capsules) : (j += 1) {
                const cj = capsules[j].atTime(t);
                const res = cap.collideCapsules(ci, cj);
                if (res.colliding) {
                    frame_hits += 1;
                    total_collisions += 1;
                    checksum = fnv1a64U64(checksum, (@as(u64, i) << 16) | @as(u64, j));
                    checksum = fnv1a64U64(checksum, quantize(res.t1, 1048576.0));
                    checksum = fnv1a64U64(checksum, quantize(res.t2, 1048576.0));
                    checksum = fnv1a64U64(checksum, quantize(res.signed_dist, 1048576.0));
                    checksum = fnv1a64U64(checksum, quantize(res.normal.x, 1048576.0));
                    checksum = fnv1a64U64(checksum, quantize(res.normal.y, 1048576.0));
                    checksum = fnv1a64U64(checksum, quantize(res.normal.z, 1048576.0));
                } else if (((i + j + frame) & 31) == 0) {
                    // Sample non-colliding exact distances too
                    checksum = fnv1a64U64(checksum, quantize(res.segment_dist, 65536.0));
                }
            }
        }
        checksum = fnv1a64U64(checksum, frame_hits);
    }

    checksum = fnv1a64U64(checksum, total_collisions);
    return checksum;
}
