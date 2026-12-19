const std = @import("std");
const cloud = @import("point_cloud.zig");
const octree_mod = @import("octree.zig");
const multigrid = @import("multigrid.zig");
const isosurface = @import("isosurface.zig");

/// Memory64 static arena holding oriented point cloud, adaptive 27-neighbor multigrid octree,
/// and watertight iso-surface mesh buffers. Deterministically reset on every `benchmark()` call.
const Arena = struct {
    samples: [cloud.MAX_SAMPLES]cloud.OrientedSample,
    tree: octree_mod.Octree,
    mesh: isosurface.MeshBuilder,
};

var g_arena: Arena = undefined;

inline fn quantizeF32(v: f32) i32 {
    return @intFromFloat(std.math.clamp(@round(v * 10000.0), -2.0e9, 2.0e9));
}

export fn benchmark() u64 {
    comptime {
        if (@bitSizeOf(usize) != 64) {
            @compileError("poisson-surface-reconstruction-octree requires wasm64 (memory64) 64-bit pointers");
        }
    }

    // 1. Synthesize oriented 3D point cloud (spherical-harmonics shell + genus-1 torus)
    const cloud_stats = cloud.generateOrientedCloud(&g_arena.samples);
    if (cloud_stats.count < 4000) return 0xDEAD_0001;
    const samples = g_arena.samples[0..cloud_stats.count];

    // 2. Build memory64 adaptive octree with 27-neighbor pointer adjacency
    if (!g_arena.tree.buildAdaptive(samples)) return 0xDEAD_0002;
    if (g_arena.tree.used < 2000) return 0xDEAD_0003;

    // 3. Splat oriented normals & Kazhdan-Hoppe screening weights (alpha = 2.0) and assemble Galerkin divergence
    g_arena.tree.splatAndAssemble(samples, 2.0);

    // 4. Solve screened Poisson system via cascadic + 3x V-cycle multigrid
    const solve_report = multigrid.solvePoissonMultigrid(&g_arena.tree, samples);
    if (solve_report.initial_residual <= 0.0) return 0xDEAD_0004;
    if (solve_report.final_residual >= solve_report.initial_residual * 0.25) return 0xDEAD_0005;

    // 5. Extract watertight iso-surface mesh via conforming Kuhn marching tetrahedra
    const mesh_stats = g_arena.mesh.extractIsoSurface(&g_arena.tree, solve_report.iso_value);
    if (mesh_stats.vertex_count < 1000 or mesh_stats.triangle_count < 2000) return 0xDEAD_0006;
    if (mesh_stats.surface_area <= 0.05 or mesh_stats.signed_volume <= 0.005) return 0xDEAD_0007;

    // 6. Hash quantized mesh geometry, triangle topology, octree indicator field, and solver metrics
    var hasher = std.hash.XxHash64.init(0x504F_4953_534F_4E36);

    const header_words = [_]u64{
        @intCast(cloud_stats.count),
        @intCast(g_arena.tree.used),
        @intCast(mesh_stats.vertex_count),
        @intCast(mesh_stats.triangle_count),
        @intCast(mesh_stats.active_cells),
        solve_report.total_relaxations,
        @bitCast(@as(i64, mesh_stats.euler_characteristic)),
        @bitCast(@as(i64, quantizeF32(solve_report.iso_value))),
        @bitCast(@as(i64, quantizeF32(mesh_stats.surface_area))),
        @bitCast(@as(i64, quantizeF32(mesh_stats.signed_volume))),
        @bitCast(@as(i64, quantizeF32(solve_report.final_residual))),
    };
    hasher.update(std.mem.sliceAsBytes(&header_words));

    // Quantize mesh vertices (1e-4 precision guarantees cross-engine bit-exact agreement!)
    var vi: usize = 0;
    while (vi < mesh_stats.vertex_count) : (vi += 1) {
        const p = g_arena.mesh.vertices[vi].pos;
        const qv = [_]i32{ quantizeF32(p[0]), quantizeF32(p[1]), quantizeF32(p[2]) };
        hasher.update(std.mem.sliceAsBytes(&qv));
    }

    // Hash all triangle indices
    hasher.update(std.mem.sliceAsBytes(g_arena.mesh.triangles[0..mesh_stats.triangle_count]));

    // Fold sampled finest-depth octree indicator values
    const finest_cnt = g_arena.tree.level_counts[octree_mod.MAX_DEPTH];
    var fi: usize = 0;
    while (fi < finest_cnt) : (fi += 7) {
        const n = g_arena.tree.level_lists[octree_mod.MAX_DEPTH][fi].?;
        const q = quantizeF32(n.solution);
        hasher.update(std.mem.asBytes(&q));
    }

    return hasher.final();
}
