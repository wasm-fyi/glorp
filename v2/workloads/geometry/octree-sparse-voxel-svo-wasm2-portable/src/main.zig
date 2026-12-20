const std = @import("std");
const morton = @import("morton.zig");
const scene = @import("scene.zig");
const svo = @import("svo.zig");
const dag = @import("dag.zig");
const raycast = @import("raycast.zig");

/// Memory64 static arena holding voxel pool, Laine-Karras SVO pool, and deduplicated SVDAG pool.
/// All state is deterministically reset at the start of every `benchmark()` invocation.
const Arena = struct {
    voxels: [scene.MAX_VOXELS]morton.VoxelInput,
    svo_pool: svo.SvoPool,
    dag_pool: dag.DagPool,
};

var g_arena: Arena = undefined;

export fn benchmark() u64 {
    comptime {
        if (@bitSizeOf(usize) != 64) {
            @compileError("octree-sparse-voxel-svo requires wasm64 (memory64) 64-bit pointers");
        }
    }

    // 1. Synthesize billion-voxel (1024^3 virtual grid) multi-structure scene & Morton sort
    const scene_stats = scene.generateBillionVoxelScene(&g_arena.voxels);
    if (scene_stats.unique_voxels < 15000) return 0xDEAD_0001;

    const active_voxels = g_arena.voxels[0..scene_stats.unique_voxels];

    // 2. Build 64-bit pointer-based Laine-Karras Sparse Voxel Octree (depth 10)
    const svo_res = g_arena.svo_pool.build(active_voxels) orelse return 0xDEAD_0002;
    if (svo_res.root.voxel_count != scene_stats.unique_voxels) return 0xDEAD_0003;

    // 3. Compress SVO into deduplicated Sparse Voxel DAG via bottom-up hash-consing
    const dag_res = g_arena.dag_pool.buildFromSvo(svo_res.root) orelse return 0xDEAD_0004;
    if (dag_res.root.voxel_count != svo_res.root.voxel_count) return 0xDEAD_0005;
    if (dag_res.unique_nodes >= svo_res.node_count) return 0xDEAD_0006; // must achieve real DAG deduplication!

    // 4. Verify 100% bit-exact point-query equivalence between SVO and SVDAG
    var verified_queries: u64 = 0;
    var qi: usize = 0;
    while (qi < active_voxels.len) : (qi += 13) {
        const v = active_voxels[qi];
        const xyz = morton.decode3D(v.morton);
        const s_leaf = svo.lookupVoxel(svo_res.root, xyz[0], xyz[1], xyz[2]) orelse return 0xDEAD_0007;
        const d_leaf = dag.lookupVoxel(dag_res.root, xyz[0], xyz[1], xyz[2]) orelse return 0xDEAD_0008;
        if (s_leaf.material != v.material or
            d_leaf.material != v.material or
            s_leaf.oct_normal != d_leaf.oct_normal or
            s_leaf.contour != d_leaf.contour)
        {
            return 0xDEAD_0009;
        }
        verified_queries += 1;
    }

    // Also verify empty-space negative queries match on both SVO and SVDAG
    var empty_checks: u64 = 0;
    var ei: u32 = 0;
    while (ei < 512) : (ei += 1) {
        const ex = (ei * 37 + 19) & 1023;
        const ey = (ei * 73 + 5) & 1023;
        const ez = (ei * 101 + 41) & 1023;
        const s_opt = svo.lookupVoxel(svo_res.root, ex, ey, ez);
        const d_opt = dag.lookupVoxel(dag_res.root, ex, ey, ez);
        if ((s_opt == null) != (d_opt == null)) return 0xDEAD_000A;
        if (s_opt == null) empty_checks += 1;
    }

    // 5. Laine-Karras parametric raycasting & ambient occlusion directly on 64-bit SVDAG
    const render_res = raycast.renderAndVerify(dag_res.root, svo_res.root);
    if (render_res.primary_hits < 100) return 0xDEAD_000B;
    if (render_res.verified_svo_matches != render_res.primary_hits) return 0xDEAD_000C;

    // 6. Fold DAG topology, compression stats, level histograms, and rendered framebuffer checksum
    var hasher = std.hash.XxHash64.init(0x4F43_5452_4545_5356);
    const words = [_]u64{
        @intCast(scene_stats.unique_voxels),
        @intCast(svo_res.node_count),
        @intCast(svo_res.leaf_count),
        @intCast(svo_res.far_pointer_blocks),
        @intCast(dag_res.unique_nodes),
        @intCast(dag_res.dedup_merges),
        dag_res.root.hash,
        verified_queries,
        empty_checks,
        render_res.rays_cast,
        render_res.primary_hits,
        render_res.ao_hits,
        render_res.total_steps,
        render_res.checksum,
    };
    hasher.update(std.mem.sliceAsBytes(&words));
    hasher.update(std.mem.sliceAsBytes(&svo_res.level_counts));
    hasher.update(std.mem.sliceAsBytes(&dag_res.level_unique_counts));
    return hasher.final();
}
