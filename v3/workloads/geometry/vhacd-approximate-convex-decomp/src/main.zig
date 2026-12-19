const std = @import("std");
const mesh_mod = @import("mesh.zig");
const voxelizer = @import("voxelizer.zig");
const vhacd = @import("vhacd.zig");

/// Static memory64 arena holding concave meshes, 3D SAT voxelizer, and V-HACD engine.
/// All state is deterministically reset at the start of every `benchmark()` invocation.
const Arena = struct {
    mesh: mesh_mod.Mesh,
    vox: voxelizer.Voxelizer,
    engine: vhacd.VhacdEngine,
};

var g_arena: Arena = undefined;

fn runMeshVhacd(mesh_kind: u8) ?vhacd.DecompReport {
    if (mesh_kind == 0) {
        g_arena.mesh.buildMechanicalClamp();
    } else {
        g_arena.mesh.buildCrossJack();
    }

    const v_stats = g_arena.vox.voxelize(&g_arena.mesh);
    if (v_stats.total_voxels < 800 or v_stats.interior_voxels < 100) return null;

    const report = g_arena.engine.decompose(
        g_arena.vox.voxels[0..v_stats.total_voxels],
        0.02, // max concavity threshold
        5, // max BSP recursion depth
        6, // target hulls for merge pass
    );

    // Verify 100% voxel volume conservation across all output convex hull pieces
    if (report.conserved_voxels != report.total_voxels) return null;
    // Verify genuine concavity reduction on concave geometry
    if (report.initial_concavity < 0.25) return null;
    if (report.final_concavity >= report.initial_concavity * 0.40) return null;
    if (report.final_hull_count < 4 or report.total_hull_faces < 40) return null;

    return report;
}

export fn benchmark() u64 {
    comptime {
        if (@bitSizeOf(usize) != 64) {
            @compileError("vhacd-approximate-convex-decomp requires wasm64 (memory64) 64-bit pointers");
        }
    }

    // 1. Decompose Concave Mesh 0: Articulated Mechanical C-Clamp & Arch Bridge
    const r0 = runMeshVhacd(0) orelse return 0xDEAD_0001;

    // 2. Decompose Concave Mesh 1: 6-Arm 3D Orthogonal Cross-Frame / Jack
    const r1 = runMeshVhacd(1) orelse return 0xDEAD_0002;

    var hasher = std.hash.XxHash64.init(0x5648_4143_4436_3400);
    const words = [_]u64{
        @intCast(r0.total_voxels),
        r0.split_count,
        r0.merge_count,
        r0.final_hull_count,
        r0.total_hull_vertices,
        r0.total_hull_faces,
        r0.total_planes_eval,
        r0.digest,
        @intCast(r1.total_voxels),
        r1.split_count,
        r1.merge_count,
        r1.final_hull_count,
        r1.total_hull_vertices,
        r1.total_hull_faces,
        r1.total_planes_eval,
        r1.digest,
    };
    hasher.update(std.mem.sliceAsBytes(&words));
    return hasher.final();
}
