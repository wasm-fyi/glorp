const std = @import("std");
const math3d = @import("math3d.zig");
const baker = @import("mesh_baker.zig");
const sampler = @import("hull_sampler.zig");
const Vec3 = math3d.Vec3;
const Quat = math3d.Quat;

pub extern "sdf_bank" fn sdf_bank_reset() void;
pub extern "sdf_bank" fn sdf_bank_query_count() u64;

var heap_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn quantizeF32(x: f32, scale: f32) u64 {
    const clamped = std.math.clamp(x * scale, -1.0e14, 1.0e14);
    const rounded: i64 = @intFromFloat(@round(clamped));
    return @bitCast(rounded);
}

fn simulateConcaveEnvironment(
    alloc: std.mem.Allocator,
    sdf: baker.SdfGridDesc,
    seed: u64,
    num_hulls: usize,
    steps: usize,
) !struct { contacts: u64, impulse: f32, max_pen: f32, ke: f32, pos_sum: f32 } {
    var rng = math3d.SplitMix64.init(seed);
    const hulls = try alloc.alloc(sampler.DynamicHull, num_hulls);
    const sample_pts = try sampler.buildChamferHullSamples(alloc, 0.24, 0.18, 0.22, 6);
    const scratch_contacts = try alloc.alloc(sampler.ContactSample, 256);

    for (hulls, 0..) |*h, idx| {
        const ang = (2.0 * std.math.pi) * @as(f32, @floatFromInt(idx)) / @as(f32, @floatFromInt(num_hulls));
        const rad = 0.55 + 0.18 * rng.nextF32(-1.0, 1.0);
        const mass: f32 = 2.4 + 0.4 * @as(f32, @floatFromInt(idx % 3));
        h.* = .{
            .pos = Vec3.init(rad * @cos(ang), 1.55 + 0.22 * @as(f32, @floatFromInt(idx)), rad * @sin(ang)),
            .vel = Vec3.init(rng.nextF32(-0.8, 0.8), -1.5, rng.nextF32(-0.8, 0.8)),
            .rot = Quat.identity(),
            .omega = Vec3.init(rng.nextF32(-2.0, 2.0), rng.nextF32(-2.0, 2.0), rng.nextF32(-2.0, 2.0)),
            .mass = mass,
            .inv_mass = 1.0 / mass,
            .inv_inertia = 1.0 / (0.14 * mass),
            .restitution = 0.35,
            .friction = 0.45,
            .sample_pts = sample_pts,
            .contacts_generated = 0,
            .max_penetration = 0.0,
            .impulse_sum = 0.0,
        };
    }

    const dt: f32 = 1.0 / 60.0;
    const grav = Vec3.init(0.0, -9.81, 0.0);
    var total_contacts: u64 = 0;

    for (0..steps) |_| {
        for (hulls) |*h| {
            h.vel = h.vel.add(grav.scale(dt));
            h.pos = h.pos.add(h.vel.scale(dt));
            h.rot = h.rot.integrate(h.omega, dt);

            const c_cnt = sampler.sampleAndResolveHullContacts(h, sdf, dt, 0.04, scratch_contacts);
            total_contacts += c_cnt;

            // Mild angular damping
            h.omega = h.omega.scale(0.996);
        }
    }

    var imp_sum: f32 = 0.0;
    var max_pen: f32 = 0.0;
    var ke: f32 = 0.0;
    var pos_sum: f32 = 0.0;
    for (hulls, 0..) |h, i| {
        imp_sum += h.impulse_sum;
        if (h.max_penetration > max_pen) max_pen = h.max_penetration;
        ke += 0.5 * h.mass * h.vel.normSq();
        const w = @as(f32, @floatFromInt((i % 5) + 1)) * 0.25;
        pos_sum += (h.pos.x * 1.1 + h.pos.y * 1.7 + h.pos.z * 2.3) * w;
    }

    return .{
        .contacts = total_contacts,
        .impulse = imp_sum,
        .max_pen = max_pen,
        .ke = ke,
        .pos_sum = pos_sum,
    };
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();
    sdf_bank_reset();

    const bowl_mesh = baker.buildConcaveBowlMesh(alloc) catch @trap();
    const sdf0 = baker.bakeMeshToMemory64Sdf(
        alloc,
        bowl_mesh,
        0,
        24,
        24,
        24,
        Vec3.init(-2.4, -0.5, -2.4),
        0.20,
    ) catch @trap();

    const ring_mesh = baker.buildConcaveTorusRingMesh(alloc) catch @trap();
    const sdf1 = baker.bakeMeshToMemory64Sdf(
        alloc,
        ring_mesh,
        1,
        24,
        24,
        24,
        Vec3.init(-2.1, -0.2, -2.1),
        0.18,
    ) catch @trap();

    const r0 = simulateConcaveEnvironment(alloc, sdf0, 0x5df001001, 5, 48) catch @trap();
    const r1 = simulateConcaveEnvironment(alloc, sdf1, 0x5df002002, 5, 48) catch @trap();

    if (r0.contacts == 0 or r1.contacts == 0 or r0.impulse <= 0.0 or r1.impulse <= 0.0) {
        @trap();
    }

    var hasher = std.hash.Fnv1a_64.init();
    var buf: [8]u8 = undefined;

    const vals = [_]u64{
        r0.contacts,
        quantizeF32(r0.impulse, 100.0),
        quantizeF32(r0.max_pen, 10000.0),
        quantizeF32(r0.ke, 100.0),
        quantizeF32(r0.pos_sum, 1000.0),
        r1.contacts,
        quantizeF32(r1.impulse, 100.0),
        quantizeF32(r1.max_pen, 10000.0),
        quantizeF32(r1.ke, 100.0),
        quantizeF32(r1.pos_sum, 1000.0),
        sdf_bank_query_count(),
    };

    for (vals) |v| {
        std.mem.writeInt(u64, &buf, v, .little);
        hasher.update(&buf);
    }
    return hasher.final();
}
