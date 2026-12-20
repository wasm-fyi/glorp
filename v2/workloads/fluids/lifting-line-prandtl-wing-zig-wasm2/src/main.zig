const std = @import("std");
const ll = @import("lifting_line.zig");

fn mixF64(hasher: *std.hash.Fnv1a_64, v: f64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, @as(u64, @bitCast(v)), .little);
    hasher.update(&buf);
}

export fn benchmark() u64 {
    ll.initWing(&ll.solver);

    var hasher = std.hash.Fnv1a_64.init();
    var cl_max: f64 = -10.0;
    var stalled_at_high_aoa: u32 = 0;

    // Sweep 15 angles of attack from -2 deg to +26 deg
    var k: usize = 0;
    while (k < 15) : (k += 1) {
        const aoa = -2.0 + @as(f64, @floatFromInt(k)) * 2.0;
        const pt = ll.solveAngleOfAttack(&ll.solver, aoa);
        if (std.math.isNan(pt.cl) or std.math.isNan(pt.cdi)) return 0;
        if (pt.cl > cl_max) cl_max = pt.cl;
        stalled_at_high_aoa = pt.stalled_stations;

        mixF64(&hasher, pt.cl);
        mixF64(&hasher, pt.cdi);
        mixF64(&hasher, pt.cdp);
        mixF64(&hasher, pt.oswald_e);
        mixF64(&hasher, pt.root_bending);

        // Hash spanwise circulation sheet at each AoA
        for (0..ll.N_STATIONS) |i| {
            mixF64(&hasher, ll.solver.gamma[i]);
        }
    }

    // Physical sanity checks: wing generates realistic Cl_max and stalls at +26 deg
    if (cl_max < 0.8 or stalled_at_high_aoa == 0) return 0;
    return hasher.final();
}
