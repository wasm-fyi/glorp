const std = @import("std");
const so3 = @import("so3.zig");
const gyro = @import("gyro.zig");
const Vec3 = so3.Vec3;
const Mat3 = so3.Mat3;
const GyroBody = gyro.GyroBody;

fn qVal(v: f64, scale: f64) i64 {
    return @intFromFloat(@round(v * scale));
}

fn hashBody(hasher: *std.hash.XxHash64, body: *const GyroBody) void {
    const vals = [_]i64{
        qVal(body.omega.x, 1e6),
        qVal(body.omega.y, 1e6),
        qVal(body.omega.z, 1e6),
        qVal(body.rot.m[0], 1e6),
        qVal(body.rot.m[2], 1e6),
        qVal(body.rot.m[4], 1e6),
        qVal(body.rot.m[5], 1e6),
        qVal(body.rot.m[8], 1e6),
        qVal(body.totalEnergy(), 1e6),
    };
    hasher.update(std.mem.sliceAsBytes(&vals));
}

fn verifyGyroPhysics() u64 {
    // 1. Torque-free symmetric top nutation:
    //    I1=I2=0.04, I3=0.08, w3=25 rad/s => body precession Omega_b = ((0.08-0.04)/0.04)*25 = 25 rad/s.
    //    After t = pi / 25, w1 reverses sign from +3.0 to -3.0!
    const dt_free: f64 = std.math.pi / 2500.0;
    var sym = GyroBody{
        .inertia = .{ .x = 0.04, .y = 0.04, .z = 0.08 },
        .omega = .{ .x = 3.0, .y = 0.0, .z = 25.0 },
        .rot = Mat3.identity(),
        .com_body = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
        .mass = 0.0,
        .gravity_y = 0.0,
    };
    const e0_free = sym.totalEnergy();
    const l0_free = sym.angularMomentumWorld();

    for (0..100) |_| {
        sym.stepRK4(dt_free);
    }
    if (@abs(sym.omega.x + 3.0) > 1e-6) return 0xDEAD_0004_0000_0010;
    if (@abs(sym.omega.y) > 1e-6) return 0xDEAD_0004_0000_0011;
    if (@abs(sym.totalEnergy() - e0_free) > 1e-8) return 0xDEAD_0004_0000_0012;
    const l1_free = sym.angularMomentumWorld();
    if (l1_free.sub(l0_free).norm() / l0_free.norm() > 1e-6) return 0xDEAD_0004_0000_0013;
    if (sym.rot.orthoError() > 1e-10) return 0xDEAD_0004_0000_0014;

    // 2. Heavy Lagrange spinning top in gravity (steady precession + nutation):
    //    Spin axis = body +Z, tilted from world +Y by theta = 25 deg around X.
    const tilt: f64 = 25.0 * std.math.pi / 180.0;
    // Rotate body +Z toward world +Y: rot_x(-pi/2 + tilt) maps body +Z to (0, cos(tilt), sin(tilt))
    const rot_top = Mat3.fromAxisAngle(.{ .x = 1.0, .y = 0.0, .z = 0.0 }, -(0.5 * std.math.pi - tilt));
    var top = GyroBody{
        .inertia = .{ .x = 0.015, .y = 0.015, .z = 0.025 },
        .omega = .{ .x = 0.0, .y = 0.0, .z = 85.0 },
        .rot = rot_top,
        .com_body = .{ .x = 0.0, .y = 0.0, .z = 0.14 },
        .mass = 1.25,
        .gravity_y = 9.81,
    };
    const e0_top = top.totalEnergy();
    const axis_start = top.rot.mulVec(.{ .x = 0.0, .y = 0.0, .z = 1.0 });
    const phi_start = std.math.atan2(axis_start.x, axis_start.z);

    const dt_top: f64 = 0.001;
    const steps_top: usize = 600;
    for (0..steps_top) |_| {
        top.stepRK4(dt_top);
    }
    if (@abs(top.totalEnergy() - e0_top) > 1e-4) return 0xDEAD_0004_0000_0020;
    if (top.rot.orthoError() > 1e-9) return 0xDEAD_0004_0000_0021;

    const axis_end = top.rot.mulVec(.{ .x = 0.0, .y = 0.0, .z = 1.0 });
    const phi_end = std.math.atan2(axis_end.x, axis_end.z);
    // Theoretical steady precession rate: Omega_p = m*g*l / (I3 * w3)
    const exp_omega_p = (top.mass * top.gravity_y * 0.14) / (top.inertia.z * 85.0);
    const exp_dphi = exp_omega_p * (@as(f64, @floatFromInt(steps_top)) * dt_top);
    var got_dphi = @abs(phi_end - phi_start);
    if (got_dphi > std.math.pi) got_dphi = 2.0 * std.math.pi - got_dphi;
    if (@abs(got_dphi - exp_dphi) > 0.15) return 0xDEAD_0004_0000_0022;

    // 3. Dzhanibekov effect (intermediate-axis theorem):
    //    I1 < I2 < I3, spin near I2 with tiny perturbation -> omega_y flips from +18 to -18!
    var wingnut = GyroBody{
        .inertia = .{ .x = 0.02, .y = 0.05, .z = 0.09 },
        .omega = .{ .x = 0.05, .y = 18.0, .z = 0.0 },
        .rot = Mat3.identity(),
        .com_body = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
        .mass = 0.0,
        .gravity_y = 0.0,
    };
    const e0_dz = wingnut.totalEnergy();
    const l0_dz = wingnut.angularMomentumWorld();
    var min_wy: f64 = 18.0;
    for (0..1800) |_| {
        wingnut.stepRK4(0.001);
        if (wingnut.omega.y < min_wy) min_wy = wingnut.omega.y;
    }
    if (min_wy > -16.5) return 0xDEAD_0004_0000_0030;
    if (@abs(wingnut.totalEnergy() - e0_dz) > 1e-7) return 0xDEAD_0004_0000_0031;
    if (wingnut.angularMomentumWorld().sub(l0_dz).norm() / l0_dz.norm() > 1e-5) return 0xDEAD_0004_0000_0032;

    return 0;
}

export fn benchmark() u64 {
    const err = verifyGyroPhysics();
    if (err != 0) {
        return err;
    }

    var hasher = std.hash.XxHash64.init(0x9e3779b97f4a7c15);

    // Suite 1: Fast-precessing gravity tops at 4 spin rates and tilt angles
    for (0..4) |cfg| {
        const tilt = (15.0 + 10.0 * @as(f64, @floatFromInt(cfg))) * std.math.pi / 180.0;
        const spin = 60.0 + 25.0 * @as(f64, @floatFromInt(cfg));
        var top = GyroBody{
            .inertia = .{ .x = 0.012, .y = 0.012, .z = 0.022 },
            .omega = .{ .x = 1.2 * @as(f64, @floatFromInt(cfg)), .y = -0.6, .z = spin },
            .rot = Mat3.fromAxisAngle(.{ .x = 1.0, .y = 0.0, .z = 0.0 }, -(0.5 * std.math.pi - tilt)),
            .com_body = .{ .x = 0.0, .y = 0.0, .z = 0.13 },
            .mass = 1.1 + 0.2 * @as(f64, @floatFromInt(cfg)),
            .gravity_y = 9.81,
        };
        for (0..1200) |step| {
            top.stepRK4(0.001);
            if ((step % 200) == 199) {
                top.rot = top.rot.orthonormalize();
                hashBody(&hasher, &top);
            }
        }
    }

    // Suite 2: Dzhanibekov intermediate-axis flip trajectories
    for (0..3) |cfg| {
        var body = GyroBody{
            .inertia = .{
                .x = 0.018 + 0.004 * @as(f64, @floatFromInt(cfg)),
                .y = 0.052,
                .z = 0.095 + 0.01 * @as(f64, @floatFromInt(cfg)),
            },
            .omega = .{ .x = 0.04 + 0.02 * @as(f64, @floatFromInt(cfg)), .y = 20.0, .z = 0.01 },
            .rot = Mat3.fromAxisAngle(.{ .x = 0.3, .y = 0.7, .z = 0.6 }, 0.4 * @as(f64, @floatFromInt(cfg))),
            .com_body = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
            .mass = 0.0,
            .gravity_y = 0.0,
        };
        for (0..1600) |step| {
            body.stepRK4(0.001);
            if ((step % 200) == 199) {
                body.rot = body.rot.orthonormalize();
                hashBody(&hasher, &body);
            }
        }
    }

    return hasher.final();
}
