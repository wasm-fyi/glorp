const std = @import("std");
const la = @import("linalg.zig");
const hx = @import("hexapod.zig");

var g_fba_buf: [16384]u8 = undefined;

inline fn quantI32(v: f64, scale: f64) i32 {
    const x = @round(v * scale);
    if (x >= 2147483520.0) return std.math.maxInt(i32);
    if (x <= -2147483648.0) return std.math.minInt(i32);
    return @intFromFloat(x);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_fba_buf);
    const alloc = fba.allocator();

    const geom = hx.initFlightSimHexapod();
    const steps: usize = 240;

    const tel = alloc.alloc(i32, steps * 4) catch return 0xDEAD0001;
    const prev_lens = alloc.alloc(f64, 6) catch return 0xDEAD0002;
    @memset(prev_lens, 1.5);

    var fk_guess = hx.Pose{
        .t = la.vec3(0.0, 0.0, 1.38),
        .r = la.Mat3.ident(),
    };

    var hasher = std.hash.Fnv1a_64.init();
    var max_fk_err: f64 = 0.0;
    var min_jac_det: f64 = 1e9;
    var total_fk_iters: u32 = 0;

    for (0..steps) |s| {
        const t = @as(f64, @floatFromInt(s)) * 0.025;
        // 6-DOF flight simulator motion cueing profile: banked turn + turbulence heave
        const x = 0.18 * @sin(1.1 * t);
        const y = 0.16 * @cos(0.9 * t);
        const z = 1.42 + 0.14 * @sin(1.7 * t);
        const roll = 0.19 * @sin(1.3 * t);
        const pitch = 0.16 * @cos(1.05 * t);
        const yaw = 0.24 * @sin(0.65 * t);

        const desired_pose = hx.Pose{
            .t = la.vec3(x, y, z),
            .r = la.Mat3.fromEulerZYX(roll, pitch, yaw),
        };

        const ik = hx.inverseKinematics(&geom, desired_pose);
        const abs_det = @abs(ik.inv_jac_det);
        if (abs_det < min_jac_det) min_jac_det = abs_det;

        // Simulate 20-micrometer encoder quantization and solve FK from previous pose
        var meas_lens: [6]f64 = undefined;
        for (0..6) |i| {
            meas_lens[i] = @round(ik.lengths[i] * 50000.0) / 50000.0;
        }
        @memcpy(prev_lens, &meas_lens);

        const fk = hx.forwardKinematicsNewton(&geom, &meas_lens, fk_guess);
        fk_guess = fk.pose;
        total_fk_iters += fk.iterations;

        const pos_err = la.norm3(fk.pose.t - desired_pose.t);
        if (pos_err > max_fk_err) max_fk_err = pos_err;

        // Pack 4-lane SIMD f32 telemetry (leg lengths + FK Z + roll proxy)
        const v_tel = la.Vec4f{
            @floatCast(ik.lengths[0]),
            @floatCast(ik.lengths[3]),
            @floatCast(fk.pose.t[2]),
            @floatCast(fk.pose.r.rows[2][0]),
        } * @as(la.Vec4f, @splat(10000.0));

        tel[s * 4 + 0] = quantI32(@floatCast(v_tel[0]), 1.0);
        tel[s * 4 + 1] = quantI32(@floatCast(v_tel[1]), 1.0);
        tel[s * 4 + 2] = quantI32(@floatCast(v_tel[2]), 1.0);
        tel[s * 4 + 3] = quantI32(@floatCast(v_tel[3]), 1.0);
    }

    hasher.update(std.mem.sliceAsBytes(tel));

    var summary = [8]i32{
        quantI32(fk_guess.t[0], 100000.0),
        quantI32(fk_guess.t[1], 100000.0),
        quantI32(fk_guess.t[2], 100000.0),
        quantI32(max_fk_err, 1000000.0),
        quantI32(min_jac_det, 100000.0),
        @intCast(total_fk_iters),
        quantI32(prev_lens[0], 100000.0),
        quantI32(prev_lens[5], 100000.0),
    };
    hasher.update(std.mem.sliceAsBytes(&summary));
    return hasher.final();
}
