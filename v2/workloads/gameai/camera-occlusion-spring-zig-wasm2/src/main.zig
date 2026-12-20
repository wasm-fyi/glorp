const std = @import("std");
const m = @import("math3d.zig");
const cam = @import("spring_camera.zig");
const Vec3 = m.Vec3;

fn quantizeF32(x: f32) i32 {
    const c = m.clampF32(x, -1000.0, 1000.0);
    return @intFromFloat(c * 65536.0);
}

fn verifySpringAndSweep() bool {
    // 1. Critically-damped spring convergence on fixed step target
    var sp = cam.SpringScalar{ .value = 0.0, .velocity = 0.0 };
    for (0..180) |_| {
        _ = sp.step(4.2, 0.15, 1.0 / 60.0);
    }
    if (@abs(sp.value - 4.2) > 1e-3) return false;

    // 2. Swept-sphere against pillar stops before entering pillar core
    const scene = [_]cam.Collider{
        .{ .capsule = .{ .a = Vec3.init(0, 0, -2.0), .b = Vec3.init(0, 4.0, -2.0), .radius = 0.5 } },
    };
    const hit = cam.sweepScene(Vec3.init(0, 1.5, 0), Vec3.init(0, 1.5, -4.0), 0.28, &scene);
    if (!hit.hit or hit.t < 0.25 or hit.t > 0.36) return false;

    return true;
}

export fn benchmark() u64 {
    if (!verifySpringAndSweep()) return 0xDEAD_0001;

    // Obstacle course: corridor walls, ceiling overhang, cylindrical pillars, central statue sphere
    const scene = [_]cam.Collider{
        // Left & right corridor walls (z in [2, 16])
        .{ .aabb = .{ .min = Vec3.init(-3.2, 0.0, 2.0), .max = Vec3.init(-2.2, 4.5, 16.0) } },
        .{ .aabb = .{ .min = Vec3.init(2.2, 0.0, 2.0), .max = Vec3.init(3.2, 4.5, 16.0) } },
        // Low archway lintel at z in [9.5, 11.0]
        .{ .aabb = .{ .min = Vec3.init(-2.4, 2.4, 9.5), .max = Vec3.init(2.4, 4.5, 11.0) } },
        // Two stone pillars in courtyard
        .{ .capsule = .{ .a = Vec3.init(-3.5, 0.0, 22.0), .b = Vec3.init(-3.5, 5.0, 22.0), .radius = 0.75 } },
        .{ .capsule = .{ .a = Vec3.init(3.5, 0.0, 22.0), .b = Vec3.init(3.5, 5.0, 22.0), .radius = 0.75 } },
        // Central orb monument
        .{ .sphere = .{ .center = Vec3.init(0.0, 2.2, 26.0), .radius = 1.1 } },
        // Arena outer wall behind player
        .{ .aabb = .{ .min = Vec3.init(-12.0, 0.0, -3.0), .max = Vec3.init(12.0, 6.0, -2.0) } },
    };

    var rig = cam.CameraRig.init(Vec3.init(0.0, 0.0, 0.0));
    var player_pos = Vec3.init(0.0, 0.0, 0.0);
    var player_vel = Vec3.init(0.0, 0.0, 0.0);
    const dt: f32 = 1.0 / 60.0;

    var hasher = std.hash.XxHash64.init(0x9e3779b97f4a7c15);

    const total_frames: usize = 1800;
    for (0..total_frames) |frame| {
        const t = @as(f32, @floatFromInt(frame)) * dt;

        // Scripted 30-second traversal: walk through narrow corridor -> archway -> strafe around pillars
        var target_vel = Vec3.init(0, 0, 0);
        var desired_yaw: f32 = 0.0;
        var desired_pitch: f32 = 0.24;
        var has_poi = false;
        var poi_pos = Vec3.init(0.0, 2.2, 26.0);

        if (t < 8.0) {
            target_vel = Vec3.init(0.6 * @sin(t * 1.4), 0.0, 2.2);
            desired_yaw = 0.22 * @sin(t * 0.9);
            desired_pitch = 0.22 + 0.10 * @cos(t * 0.7);
        } else if (t < 15.0) {
            target_vel = Vec3.init(1.1 * @cos(t * 1.1), 0.0, 1.8);
            desired_yaw = 0.65 * @sin((t - 8.0) * 0.7);
            desired_pitch = 0.30;
            has_poi = true;
        } else {
            const ang = (t - 15.0) * 0.55;
            const orbit_target = Vec3.init(4.8 * @sin(ang), 0.0, 26.0 - 4.8 * @cos(ang));
            target_vel = orbit_target.sub(player_pos).scale(1.6);
            desired_yaw = ang + 0.15 * @sin(t * 2.1);
            desired_pitch = 0.26 + 0.12 * @sin(t * 0.5);
            has_poi = true;
            poi_pos = Vec3.init(0.0, 2.2 + 0.4 * @sin(t * 1.3), 26.0);
        }

        player_vel = player_vel.lerp(target_vel, 0.15);
        player_pos = player_pos.add(player_vel.scale(dt));

        rig.update(player_pos, player_vel, poi_pos, has_poi, desired_yaw, desired_pitch, &scene, dt);

        if ((frame & 3) == 0) {
            const vals = [_]i32{
                quantizeF32(rig.last_pos.x),
                quantizeF32(rig.last_pos.y),
                quantizeF32(rig.last_pos.z),
                quantizeF32(rig.arm_spring.value),
                quantizeF32(rig.shoulder_spring.value),
                quantizeF32(rig.last_framing_score),
            };
            hasher.update(std.mem.sliceAsBytes(&vals));
        }
    }

    return hasher.final();
}
