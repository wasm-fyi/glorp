const std = @import("std");
const mesh_gen = @import("mesh_gen.zig");
const kv = @import("kelvin_voigt.zig");

var g_heap: [512 * 1024]u8 = undefined;

fn quantizeF64(v: f64, scale: f64) u64 {
    const clamped = std.math.clamp(v, -1000.0, 1000.0);
    const q: i64 = @intFromFloat(@round(clamped * scale));
    return @bitCast(q);
}

fn verifyKelvinVoigtDecay(alloc: std.mem.Allocator) !bool {
    var blob = try mesh_gen.buildConcentricBubble(
        alloc,
        .{ .x = 0.0, .y = 3.0 },
        1.0,
        1.0,
        2,
        240.0,
        320.0,
        2.4,
        0.0,
    );
    // Stretch radial vertices by 15% and verify damped energy decays cleanly without instability
    for (1..blob.pos.len) |i| {
        blob.pos[i].x *= 1.15;
        blob.pos[i].y = 3.0 + (blob.pos[i].y - 3.0) * 1.15;
    }
    const e0 = kv.computeTotalEnergy(&blob, 0.0);
    var s: u32 = 0;
    while (s < 600) : (s += 1) {
        kv.accumulateInternalForces(&blob, 0.0);
        kv.integrateSymplecticEuler(&blob, 0.0006);
    }
    const e1 = kv.computeTotalEnergy(&blob, 0.0);
    return e1 < e0 * 0.45 and !std.math.isNan(e1);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap);
    const alloc = fba.allocator();

    const ok = verifyKelvinVoigtDecay(alloc) catch return 0xDEAD_0003_0000_0001;
    if (!ok) return 0xDEAD_0003_0000_0002;

    fba.reset();

    // Soft pressurized circular bubble (5 concentric rings: 91 vertices, 150 triangles)
    var bubble_a = mesh_gen.buildConcentricBubble(
        alloc,
        .{ .x = -0.30, .y = 1.95 },
        0.72,
        0.72,
        5,
        220.0,
        340.0,
        2.2,
        95.0,
    ) catch return 0xDEAD_0003_0000_0003;

    // Elliptical viscoelastic vesicle colliding obliquely (4 concentric rings: 61 vertices, 96 triangles)
    var bubble_b = mesh_gen.buildConcentricBubble(
        alloc,
        .{ .x = 0.85, .y = 2.65 },
        0.64,
        0.48,
        4,
        200.0,
        300.0,
        2.0,
        80.0,
    ) catch return 0xDEAD_0003_0000_0004;

    // Give initial horizontal spin/drift for rich shear deformation
    for (bubble_a.vel) |*v| v.* = .{ .x = 0.85, .y = -0.25 };
    for (bubble_b.vel) |*v| v.* = .{ .x = -1.05, .y = -0.40 };

    const gravity: f64 = 9.81;
    const dt: f64 = 0.0006;
    const num_steps: u32 = 800;

    var step: u32 = 0;
    while (step < num_steps) : (step += 1) {
        kv.accumulateInternalForces(&bubble_a, gravity);
        kv.accumulateInternalForces(&bubble_b, gravity);
        kv.applyBoundaryAndObstacleContact(&bubble_a);
        kv.applyBoundaryAndObstacleContact(&bubble_b);
        kv.applyBlobCollision(&bubble_a, &bubble_b);
        kv.integrateSymplecticEuler(&bubble_a, dt);
        kv.integrateSymplecticEuler(&bubble_b, dt);
    }

    var hasher = std.hash.Fnv1a_64.init();
    const area_a = kv.computePolygonArea(&bubble_a);
    const area_b = kv.computePolygonArea(&bubble_b);
    const energy_a = kv.computeTotalEnergy(&bubble_a, gravity);
    const energy_b = kv.computeTotalEnergy(&bubble_b, gravity);

    const scalars = [_]u64{
        quantizeF64(area_a, 1_000_000.0),
        quantizeF64(area_b, 1_000_000.0),
        quantizeF64(energy_a, 10_000.0),
        quantizeF64(energy_b, 10_000.0),
    };
    hasher.update(std.mem.sliceAsBytes(&scalars));

    const meshes = [_]*const mesh_gen.SoftBodyMesh{ &bubble_a, &bubble_b };
    for (meshes) |m| {
        for (m.pos, m.vel) |p, v| {
            const q = [_]u64{
                quantizeF64(p.x, 1_000_000.0),
                quantizeF64(p.y, 1_000_000.0),
                quantizeF64(v.x, 1_000_000.0),
                quantizeF64(v.y, 1_000_000.0),
            };
            hasher.update(std.mem.sliceAsBytes(&q));
        }
    }

    return hasher.final();
}
