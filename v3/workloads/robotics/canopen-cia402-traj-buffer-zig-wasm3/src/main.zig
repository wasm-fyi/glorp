const std = @import("std");
const cia = @import("cia402.zig");
const pvt = @import("pvt_spline.zig");

fn hashBytes(h: *std.hash.Fnv1a_64, bytes: []const u8) void {
    h.update(bytes);
}

fn hashInt(h: *std.hash.Fnv1a_64, v: anytype) void {
    const T = @TypeOf(v);
    var buf: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buf, v, .little);
    h.update(&buf);
}

fn verifyGolden() bool {
    // 1. Verify CiA-402 power-up state machine sequence & fault recovery
    var drv = cia.Cia402Drive.init(1);
    if (drv.state != .switch_on_disabled) return false;
    drv.applyControlword(0x0006); // Shutdown
    if (drv.state != .ready_to_switch_on) return false;
    drv.applyControlword(0x0007); // Switch On
    if (drv.state != .switched_on) return false;
    drv.applyControlword(0x000F); // Enable Operation
    if (drv.state != .operation_enabled) return false;
    if ((drv.statusword & 0x006F) != 0x0027) return false;

    // 2. Verify Cubic Hermite boundary conditions & linear ramp zero-acceleration property
    const s0 = pvt.evalCubicHermite(0.5, 1.2, 1.7, -0.4, 0.04, 0.0);
    const s1 = pvt.evalCubicHermite(0.5, 1.2, 1.7, -0.4, 0.04, 0.04);
    if (@abs(s0.pos_rad - 0.5) > 1e-10 or @abs(s0.vel_rad_s - 1.2) > 1e-10) return false;
    if (@abs(s1.pos_rad - 1.7) > 1e-10 or @abs(s1.vel_rad_s + 0.4) > 1e-10) return false;

    // Constant velocity ramp: p0=0, v0=2.0, p1=0.04, v1=2.0 over T=0.02 -> acc == 0 everywhere
    const s_mid = pvt.evalCubicHermite(0.0, 2.0, 0.04, 2.0, 0.02, 0.01);
    if (@abs(s_mid.pos_rad - 0.02) > 1e-10 or @abs(s_mid.vel_rad_s - 2.0) > 1e-10 or @abs(s_mid.acc_rad_s2) > 1e-8) {
        return false;
    }

    // 3. RPDO1 pack -> unpack round-trip
    drv.target_pos_cnt = -123456;
    drv.torque_ff_permille = 342;
    const frame = drv.packRpdo1();
    var rx = cia.Cia402Drive.init(1);
    rx.applyControlword(0x0006);
    rx.applyControlword(0x0007);
    rx.unpackRpdo1Apply(&frame);
    if (rx.target_pos_cnt != -123456 or rx.torque_ff_permille != 342) return false;

    return true;
}

pub export fn benchmark() u64 {
    if (!verifyGolden()) {
        @trap();
    }

    var h = std.hash.Fnv1a_64.init();
    const NUM_AXES = 4;

    const axis_dyn = [NUM_AXES]pvt.JointDynamics{
        .{ .inertia_kgm2 = 0.42, .viscous_b = 0.18, .coulomb_nm = 0.35, .gravity_mgl = 0.0, .rated_torque_nm = 24.0, .counts_per_rev = 131072.0 },
        .{ .inertia_kgm2 = 0.65, .viscous_b = 0.25, .coulomb_nm = 0.50, .gravity_mgl = 8.4, .rated_torque_nm = 36.0, .counts_per_rev = 131072.0 },
        .{ .inertia_kgm2 = 0.28, .viscous_b = 0.12, .coulomb_nm = 0.22, .gravity_mgl = 3.2, .rated_torque_nm = 18.0, .counts_per_rev = 131072.0 },
        .{ .inertia_kgm2 = 0.09, .viscous_b = 0.05, .coulomb_nm = 0.10, .gravity_mgl = 0.4, .rated_torque_nm = 8.0, .counts_per_rev = 65536.0 },
    };

    var drives: [NUM_AXES]cia.Cia402Drive = undefined;
    var rings: [NUM_AXES]pvt.PvtRingBuffer(128) = undefined;
    for (0..NUM_AXES) |ax| {
        drives[ax] = cia.Cia402Drive.init(@intCast(ax + 1));
        rings[ax] = pvt.PvtRingBuffer(128).init(0.0);
    }

    // Power-up CiA-402 sequence over initial ticks, then stream 50 Hz PVT waypoints
    // while executing 1 kHz (1 ms) cyclic synchronous interpolation (2,400 ticks = 2.4 s).
    const total_ticks: usize = 2400;
    const dt_tick_s: f64 = 0.001;
    const two_pi: f64 = 2.0 * std.math.pi;

    var seq: u16 = 0;
    for (0..total_ticks) |tick| {
        // Every 20 ms (50 Hz trajectory planner), enqueue next PVT waypoint
        if (tick % 20 == 0) {
            const wp_idx = tick / 20;
            const t_wp = @as(f64, @floatFromInt(wp_idx + 1)) * 0.02;
            for (0..NUM_AXES) |ax| {
                const freq = 1.4 + @as(f64, @floatFromInt(ax)) * 0.55;
                const amp = 0.85 - @as(f64, @floatFromInt(ax)) * 0.12;
                const phase = @as(f64, @floatFromInt(ax)) * 0.7;
                // Smooth start/stop envelope
                const env = std.math.sin(std.math.pi * (@as(f64, @floatFromInt(wp_idx + 1)) / 120.0));
                const pos = amp * env * std.math.sin(freq * t_wp + phase);
                const vel = amp * env * freq * std.math.cos(freq * t_wp + phase);
                _ = rings[ax].push(.{ .pos_rad = pos, .vel_rad_s = vel, .dt_s = 0.02 });
            }
        }

        // CiA-402 controlword sequencing on ticks 0..2, then steady 0x000F
        const cw: u16 = switch (tick) {
            0 => 0x0006,
            1 => 0x0007,
            else => 0x000F,
        };

        for (0..NUM_AXES) |ax| {
            const samp = rings[ax].tick1kHz(dt_tick_s);
            const dyn = axis_dyn[ax];
            const scale = dyn.counts_per_rev / two_pi;

            var tx_drive = drives[ax];
            tx_drive.controlword = cw;
            tx_drive.target_pos_cnt = @intFromFloat(samp.pos_rad * scale);
            tx_drive.vel_ff_cnt_s = @intFromFloat(samp.vel_rad_s * scale);
            tx_drive.torque_ff_permille = pvt.computeFeedforwardTorquePermille(dyn, samp);

            const rpdo1 = tx_drive.packRpdo1();
            const rpdo2 = tx_drive.packRpdo2(seq);

            drives[ax].unpackRpdo1Apply(&rpdo1);
            drives[ax].vel_ff_cnt_s = tx_drive.vel_ff_cnt_s;
            const tpdo1 = drives[ax].stepServoPlantAndPackTpdo1();

            if ((tick & 3) == 0) {
                hashInt(&h, rpdo1.cob_id);
                hashBytes(&h, &rpdo1.data);
                hashBytes(&h, &rpdo2.data);
                hashBytes(&h, &tpdo1.data);
            }
        }
        seq +%= 1;
    }

    return h.final();
}
