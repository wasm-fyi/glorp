const std = @import("std");
const types = @import("types.zig");
const reconstruct = @import("reconstruct.zig");
const ct = @import("ct.zig");
const scenarios = @import("scenarios.zig");

var workspace: types.Workspace = .{};

fn runSimulation(steps: usize, dx: f64, dy: f64) struct { diag: scenarios.Diagnostics, max_div_seen: f64, sim_time: f64 } {
    var max_div_seen: f64 = ct.maxDivB(&workspace.u0, dx, dy);
    var sim_time: f64 = 0.0;

    var step: usize = 0;
    while (step < steps) : (step += 1) {
        // SSP-RK2 Stage 1: U1 = U0 + dt * L(U0)
        workspace.fillPrimitivesAndEmf(&workspace.u0);
        const dt = workspace.computeDt(dx, dy);
        reconstruct.computeFluxes(&workspace, &workspace.u0);
        ct.reconstructCornerEmf(&workspace);
        ct.advanceStage(&workspace, &workspace.u0, &workspace.u0, &workspace.u1, dt, dx, dy, 0.0);

        // SSP-RK2 Stage 2: U0 = 0.5 * U0 + 0.5 * (U1 + dt * L(U1))
        workspace.fillPrimitivesAndEmf(&workspace.u1);
        reconstruct.computeFluxes(&workspace, &workspace.u1);
        ct.reconstructCornerEmf(&workspace);
        ct.advanceStage(&workspace, &workspace.u0, &workspace.u1, &workspace.u0, dt, dx, dy, 0.5);

        sim_time += dt;
        const d = ct.maxDivB(&workspace.u0, dx, dy);
        if (d > max_div_seen) max_div_seen = d;
    }

    return .{
        .diag = scenarios.computeDiagnostics(&workspace.u0, dx, dy),
        .max_div_seen = max_div_seen,
        .sim_time = sim_time,
    };
}

export fn benchmark() u64 {
    const dx = 1.0 / @as(f64, @floatFromInt(types.NX));
    const dy = 1.0 / @as(f64, @floatFromInt(types.NY));

    var out_hash = std.hash.Wyhash.init(0x517CC1B727220A95);

    // Scenario 1: Orszag-Tang 2.5D MHD Vortex (tokamak-like guide field)
    scenarios.initOrszagTang(&workspace, dx, dy);
    const res1 = runSimulation(32, dx, dy);

    // Scenario 2: Solar Coronal Loop Magnetic Reconnection Current Sheet
    scenarios.initCoronalReconnection(&workspace, dx, dy);
    const res2 = runSimulation(32, dx, dy);

    // Verify exact div(B) = 0 preservation to machine precision (< 1e-11)
    const div_ok: u64 = if (res1.max_div_seen < 1.0e-11 and res2.max_div_seen < 1.0e-11) 0xD1FB0000 else 0xBAD00000;
    out_hash.update(std.mem.asBytes(&div_ok));
    out_hash.update(std.mem.asBytes(&res1.diag.field_hash));
    out_hash.update(std.mem.asBytes(&res2.diag.field_hash));
    types.hashF64(&out_hash, res1.sim_time);
    types.hashF64(&out_hash, res2.sim_time);

    // Quantized invariants for cross-runtime resilience check
    const q_me1: i64 = @intFromFloat(@round(res1.diag.magnetic_energy * 1.0e9));
    const q_ke1: i64 = @intFromFloat(@round(res1.diag.kinetic_energy * 1.0e9));
    const q_jz1: i64 = @intFromFloat(@round(res1.diag.current_enstrophy * 1.0e6));
    const q_me2: i64 = @intFromFloat(@round(res2.diag.magnetic_energy * 1.0e9));
    const q_ke2: i64 = @intFromFloat(@round(res2.diag.kinetic_energy * 1.0e9));
    const q_jz2: i64 = @intFromFloat(@round(res2.diag.current_enstrophy * 1.0e6));

    out_hash.update(std.mem.asBytes(&q_me1));
    out_hash.update(std.mem.asBytes(&q_ke1));
    out_hash.update(std.mem.asBytes(&q_jz1));
    out_hash.update(std.mem.asBytes(&q_me2));
    out_hash.update(std.mem.asBytes(&q_ke2));
    out_hash.update(std.mem.asBytes(&q_jz2));

    return out_hash.final();
}
