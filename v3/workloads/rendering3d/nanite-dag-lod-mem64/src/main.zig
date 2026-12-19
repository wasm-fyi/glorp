const std = @import("std");
const m = @import("math3d.zig");
const mesh_gen = @import("mesh_gen.zig");
const dag_mod = @import("dag_builder.zig");
const cut_mod = @import("lod_cut.zig");
const raster_mod = @import("sw_raster.zig");

const Vec3 = m.Vec3;
const Mat4 = m.Mat4;
const Frustum = m.Frustum;
const Instance = cut_mod.Instance;
const SelectedCluster = cut_mod.SelectedCluster;
const CutStats = cut_mod.CutStats;
const HiZPyramid = cut_mod.HiZPyramid;
const VisBuffer = raster_mod.VisBuffer;
const RasterStats = raster_mod.RasterStats;

// 24 MiB resettable static linear arena in native memory64 address space
const ARENA_BYTES: usize = 24 * 1024 * 1024;
var arena_mem: [ARENA_BYTES]u8 align(32) = undefined;

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    // 1. Procedurally generate high-detail 8,192-triangle base mesh
    const base_mesh = try mesh_gen.generateSculptedMesh(alloc);

    // 2. Build 4-level Nanite Cluster-Group LOD DAG with QEM boundary-locked simplification
    const dag = try dag_mod.buildNaniteDAG(base_mesh, alloc);

    // 3. Place 6 instanced assets spanning foreground (LOD 0), mid-ground (LOD 1-2), and far vista (LOD 3)
    const instances = [6]Instance{
        .{
            .id = 0,
            .world = Mat4.translateScale(0.0, 0.0, 0.0, 1.0, 1.0, 1.0),
            .pos = Vec3.init(0.0, 0.0, 0.0),
            .scale = 1.0,
            .tint = Vec3.init(1.00, 0.98, 0.95),
        },
        .{
            .id = 1,
            .world = Mat4.translateScale(-5.4, -0.2, -3.8, 1.15, 1.15, 1.15),
            .pos = Vec3.init(-5.4, -0.2, -3.8),
            .scale = 1.15,
            .tint = Vec3.init(0.92, 0.96, 1.05),
        },
        .{
            .id = 2,
            .world = Mat4.translateScale(5.6, -0.1, -4.4, 1.10, 1.10, 1.10),
            .pos = Vec3.init(5.6, -0.1, -4.4),
            .scale = 1.10,
            .tint = Vec3.init(1.06, 0.94, 0.88),
        },
        .{
            .id = 3,
            .world = Mat4.translateScale(-2.2, 0.3, -10.5, 1.6, 1.6, 1.6),
            .pos = Vec3.init(-2.2, 0.3, -10.5),
            .scale = 1.6,
            .tint = Vec3.init(0.88, 0.92, 1.02),
        },
        .{
            .id = 4,
            .world = Mat4.translateScale(4.8, 0.4, -14.2, 1.9, 1.9, 1.9),
            .pos = Vec3.init(4.8, 0.4, -14.2),
            .scale = 1.9,
            .tint = Vec3.init(0.95, 0.90, 0.98),
        },
        .{
            .id = 5,
            .world = Mat4.translateScale(-8.5, 0.8, -19.5, 2.4, 2.4, 2.4),
            .pos = Vec3.init(-8.5, 0.8, -19.5),
            .scale = 2.4,
            .tint = Vec3.init(0.84, 0.90, 0.98),
        },
    };

    const width: u32 = 160;
    const height: u32 = 120;
    var vb = try VisBuffer.init(alloc, width, height);
    var hiz = try HiZPyramid.init(alloc, width, height);
    var selected_buf = try alloc.alloc(SelectedCluster, 2048);

    // Hash all rendered frames + DAG/cut/Hi-Z/raster telemetry with real Blake3 + Wyhash
    var blake3 = std.crypto.hash.Blake3.init(.{});
    blake3.update(std.mem.asBytes(&dag.stats));

    const CamView = struct {
        eye: Vec3,
        target: Vec3,
        pixel_thresh: f32,
    };
    const views = [2]CamView{
        // View 0: Close-up foreground view exercising LOD 0 micropolygons + Hi-Z occlusion of distant peaks
        .{
            .eye = Vec3.init(0.55, 2.35, 5.10),
            .target = Vec3.init(-0.20, 0.55, -2.50),
            .pixel_thresh = 1.4,
        },
        // View 1: Elevated vista exercising continuous LOD 0 -> 1 -> 2 -> 3 cuts across all 6 instances
        .{
            .eye = Vec3.init(-6.80, 4.90, 8.60),
            .target = Vec3.init(0.80, 0.45, -6.20),
            .pixel_thresh = 1.8,
        },
    };

    const fov_rad: f32 = 52.0 * (std.math.pi / 180.0);
    const aspect: f32 = @as(f32, @floatFromInt(width)) / @as(f32, @floatFromInt(height));
    const proj = Mat4.perspective(fov_rad, aspect, 0.25, 80.0);

    for (views) |vw| {
        vb.clear();
        hiz.clear();

        const view_mat = Mat4.lookAt(vw.eye, vw.target, Vec3.init(0.0, 1.0, 0.0));
        const vp = proj.mul(view_mat);
        const frustum = Frustum.fromViewProj(vp);

        var cut_stats = std.mem.zeroes(CutStats);
        var raster_stats = std.mem.zeroes(RasterStats);

        // Two-pass Nanite Hi-Z rendering:
        // Pass A: Foreground occluder instances (0..2) -> rasterize -> build 4-level Hi-Z mip pyramid
        var sel_len_a: u32 = 0;
        for (0..3) |ii| {
            cut_mod.selectInstanceCut(
                &dag,
                &instances[ii],
                &frustum,
                vp,
                vw.eye,
                fov_rad,
                height,
                vw.pixel_thresh,
                null,
                selected_buf,
                &sel_len_a,
                &cut_stats,
            );
        }
        raster_mod.rasterizeClustersToVisBuffer(
            &dag,
            &instances,
            selected_buf[0..sel_len_a],
            vp,
            &vb,
            &raster_stats,
        );
        vb.exportDepthToHiZ(&hiz);

        // Pass B: Mid & distant instances (3..5) tested against Hi-Z pyramid for occlusion culling
        var sel_len_b: u32 = 0;
        for (3..6) |ii| {
            cut_mod.selectInstanceCut(
                &dag,
                &instances[ii],
                &frustum,
                vp,
                vw.eye,
                fov_rad,
                height,
                vw.pixel_thresh,
                &hiz,
                selected_buf,
                &sel_len_b,
                &cut_stats,
            );
        }
        raster_mod.rasterizeClustersToVisBuffer(
            &dag,
            &instances,
            selected_buf[0..sel_len_b],
            vp,
            &vb,
            &raster_stats,
        );

        // Deferred Visibility-Buffer Material Resolve Pass -> RGBA framebuffer
        raster_mod.resolveVisBufferToRGBA(&dag, &instances, vp, &vb, &raster_stats);

        blake3.update(vb.rgba);
        blake3.update(std.mem.asBytes(&cut_stats));
        blake3.update(std.mem.asBytes(&raster_stats));
    }

    var digest: [32]u8 = undefined;
    blake3.final(&digest);
    return std.hash.Wyhash.hash(0x4A414E4954456467, &digest);
}

pub export fn benchmark() u64 {
    return runPipeline() catch 0;
}
