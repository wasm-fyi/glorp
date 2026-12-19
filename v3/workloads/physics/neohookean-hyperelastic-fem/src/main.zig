const std = @import("std");
const mesh_mod = @import("mesh.zig");
const nh = @import("neohookean.zig");
const newton_cg = @import("newton_cg.zig");

const TetMesh = mesh_mod.TetMesh;
const Workspace = newton_cg.Workspace;

// Static Memory64 BSS arena managed by FixedBufferAllocator (reset each benchmark() call)
var arena_buf: [4 * 1024 * 1024]u8 align(16) = undefined;

fn quantizeF64(val: f64, scale: f64) u64 {
    const s = val * scale;
    const rounded = if (s >= 0.0) s + 0.5 else s - 0.5;
    const qi: i64 = @intFromFloat(rounded);
    return @bitCast(qi);
}

fn hashU64(h: *std.hash.XxHash64, v: u64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    h.update(&buf);
}

/// Apply extreme vertical crush + inversion to the upper half of the silicone mesh,
/// forcing hundreds of tetrahedra into negative volume (det(F) < 0) to test inversion recovery.
fn applyExtremeInversionCrush(m: *TetMesh) void {
    const mid_y: f64 = 0.42;
    for (0..m.num_nodes) |nid| {
        if (m.pinned[nid] != 0) continue;
        const b = nid * 3;
        const x0 = m.x0[b + 0];
        const y0 = m.x0[b + 1];
        const z0 = m.x0[b + 2];

        // Fold upper region cleanly through midplane so elements invert (J < 0)
        // while stretching radially like a squashed rubber balloon
        var y_new = y0;
        var radial_stretch: f64 = 1.25;
        if (y0 > mid_y) {
            y_new = mid_y - 0.65 * (y0 - mid_y);
            radial_stretch = 1.48;
        } else {
            y_new = 0.15 + 0.72 * (y0 - 0.15);
        }

        m.x[b + 0] = x0 * radial_stretch;
        m.x[b + 1] = y_new;
        m.x[b + 2] = z0 * radial_stretch;

        m.v[b + 0] = 0.0;
        m.v[b + 1] = -0.35;
        m.v[b + 2] = 0.0;
    }
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    // 8 x 5 x 5 hexes => 9*6*6 = 324 nodes (972 DOFs), 1,000 tetrahedra
    var m = TetMesh.initSiliconeOrgan(alloc, 8, 5, 5, 0.72, 0.54, 0.54) catch unreachable;
    var ws = Workspace.init(alloc, m.num_dofs, m.num_tets) catch unreachable;

    // 1. Crush & invert upper layers of the hyperelastic silicone organ
    applyExtremeInversionCrush(&m);
    const init_stats = nh.evaluateMesh(&m, m.x, null, null);

    var hasher = std.hash.XxHash64.init(0x4e454f484f4f4b33);
    hashU64(&hasher, init_stats.inverted_count);
    hashU64(&hasher, quantizeF64(init_stats.min_j, 1e5));

    // 2. Step implicit Stable Neo-Hookean Projected Newton-CG until full inversion recovery
    const dt: f64 = 1.0 / 90.0;
    const damping: f64 = 0.94;
    const floor_y: f64 = 0.08;
    const contact_stiff: f64 = 6.0e4;

    var total_cg: u32 = 0;
    var total_ls: u32 = 0;
    var last_diag: newton_cg.StepDiagnostics = undefined;

    for (0..12) |_| {
        last_diag = newton_cg.stepNewtonCG(
            &m,
            &ws,
            dt,
            damping,
            floor_y,
            contact_stiff,
            3, // 3 Projected Newton iterations per step
            40, // max PCG iterations per Newton solve
        );
        total_cg += last_diag.total_cg_iters;
        total_ls += last_diag.line_search_steps;
    }

    // Verify clean inversion recovery (started inverted, recovered to zero or fewer inverted tets)
    const recovered_flag: u64 = if (init_stats.inverted_count > 100 and last_diag.inverted_count == 0) 1 else 0;
    hashU64(&hasher, recovered_flag);
    hashU64(&hasher, last_diag.inverted_count);
    hashU64(&hasher, total_cg);
    hashU64(&hasher, total_ls);
    hashU64(&hasher, quantizeF64(last_diag.elastic_energy, 1e4));
    hashU64(&hasher, quantizeF64(last_diag.min_j, 1e5));
    hashU64(&hasher, quantizeF64(last_diag.max_j, 1e5));

    for (0..m.num_dofs) |i| {
        hashU64(&hasher, quantizeF64(m.x[i], 1e5));
        hashU64(&hasher, quantizeF64(m.v[i], 1e4));
    }

    return hasher.final();
}

test "extreme inversion crush starts inverted and recovers cleanly" {
    var local_arena: [4 * 1024 * 1024]u8 align(16) = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&local_arena);
    const alloc = fba.allocator();

    var m = try TetMesh.initSiliconeOrgan(alloc, 8, 5, 5, 0.72, 0.54, 0.54);
    var ws = try Workspace.init(alloc, m.num_dofs, m.num_tets);

    applyExtremeInversionCrush(&m);
    const init_stats = nh.evaluateMesh(&m, m.x, null, null);
    try std.testing.expect(init_stats.inverted_count > 100);
    try std.testing.expect(init_stats.min_j < 0.0);

    var last_diag: newton_cg.StepDiagnostics = undefined;
    for (0..12) |_| {
        last_diag = newton_cg.stepNewtonCG(&m, &ws, 1.0 / 90.0, 0.94, 0.08, 6.0e4, 3, 40);
    }
    try std.testing.expectEqual(@as(u32, 0), last_diag.inverted_count);
    try std.testing.expect(last_diag.min_j > 0.2);
}

