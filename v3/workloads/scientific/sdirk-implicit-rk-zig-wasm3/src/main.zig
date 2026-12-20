const std = @import("std");
const esdirk4 = @import("esdirk4.zig");
const thermal = @import("thermal_ode.zig");

var g_heap_buf: [65536]u8 = undefined;

fn hashF64(h: *std.hash.Fnv1a_64, v: f64) void {
    const q: i64 = @intFromFloat(@round(v * 1_000_000_000.0));
    h.update(std.mem.asBytes(&q));
}

fn prRhs(t: f64, y: []const f64, dydt: []f64, lambda: f64) void {
    dydt[0] = lambda * (y[0] - @cos(t)) - @sin(t);
}

fn prJac(_: f64, _: []const f64, jac: []f64, _: usize, lambda: f64) void {
    jac[0] = lambda;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    var digest = std.hash.Fnv1a_64.init();

    // 1. Stiff Prothero-Robinson verification (lambda = -5000, exact y(t) = cos(t))
    {
        var ws_pr = esdirk4.Workspace.init(alloc, 1) catch return 0xDEAD0001;
        var y_pr = [1]f64{1.0};
        const st_pr = esdirk4.integrate(
            f64,
            -5000.0,
            prRhs,
            prJac,
            &ws_pr,
            &y_pr,
            0.0,
            2.0,
            0.02,
            1.0e-7,
            1.0e-9,
        );
        if (@abs(y_pr[0] - @cos(2.0)) > 1.0e-5) {
            return 0xDEAD0002;
        }
        hashF64(&digest, y_pr[0]);
        digest.update(std.mem.asBytes(&st_pr.accepted_steps));
    }

    // 2. Su-Olson radiative-conductive thermal transfer across 4 stiffness/opacity regimes
    var ws = esdirk4.Workspace.init(alloc, thermal.THERMAL_DIM) catch return 0xDEAD0003;
    var y: [thermal.THERMAL_DIM]f64 = undefined;

    const regimes = [_]thermal.ThermalParams{
        .{ .dt_diff = 0.08, .de_diff = 0.65, .opacity = 40.0, .t_left = 1.2, .t_right = 0.25, .e_left = 2.0736, .e_right = 0.0039, .pulse_amp = 0.8 },
        .{ .dt_diff = 0.12, .de_diff = 1.10, .opacity = 160.0, .t_left = 1.35, .t_right = 0.2, .e_left = 3.3215, .e_right = 0.0016, .pulse_amp = 1.4 },
        .{ .dt_diff = 0.05, .de_diff = 0.90, .opacity = 320.0, .t_left = 1.1, .t_right = 0.3, .e_left = 1.4641, .e_right = 0.0081, .pulse_amp = 0.5 },
        .{ .dt_diff = 0.15, .de_diff = 1.40, .opacity = 500.0, .t_left = 1.4, .t_right = 0.25, .e_left = 3.8416, .e_right = 0.0039, .pulse_amp = 1.8 },
    };

    for (regimes) |params| {
        thermal.initThermalState(&y);
        const stats = esdirk4.integrate(
            thermal.ThermalParams,
            params,
            thermal.evalThermalRhs,
            thermal.evalThermalJacobian,
            &ws,
            &y,
            0.0,
            0.6,
            0.005,
            1.0e-6,
            1.0e-8,
        );

        // Verify physical positivity and boundedness
        for (y) |val| {
            if (!std.math.isFinite(val) or val < 0.0 or val > 10.0) {
                return 0xDEAD0004;
            }
            hashF64(&digest, val);
        }
        hashF64(&digest, thermal.totalThermalEnergy(&y));
        digest.update(std.mem.asBytes(&stats.accepted_steps));
        digest.update(std.mem.asBytes(&stats.lu_factorizations));
    }

    return digest.final();
}
