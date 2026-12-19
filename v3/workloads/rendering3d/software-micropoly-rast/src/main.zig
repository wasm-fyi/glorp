const std = @import("std");
const m = @import("math3d.zig");
const tess = @import("mesh_tess.zig");
const bin = @import("tile_bin.zig");
const rast = @import("micropoly_rast.zig");
const resolve = @import("vis_resolve.zig");

const Vec3 = m.Vec3;
const Mat4 = m.Mat4;

const ARENA_BYTES: usize = 20 * 1024 * 1024;
var arena_mem: [ARENA_BYTES]u8 align(32) = undefined;

fn runPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    const mesh = try tess.buildMicropolyMesh(alloc);

    const instances = [4]bin.Instance{
        .{ .id = 0, .world = Mat4.translateScale(0.0, 0.0, 0.0, 1.0, 1.0, 1.0), .tint = Vec3.init(1.0, 0.96, 0.92) },
        .{ .id = 1, .world = Mat4.translateScale(-6.2, 0.2, -3.5, 1.1, 1.1, 1.1), .tint = Vec3.init(0.88, 0.95, 1.04) },
        .{ .id = 2, .world = Mat4.translateScale(6.2, -0.1, -3.8, 1.05, 1.05, 1.05), .tint = Vec3.init(1.04, 0.92, 0.88) },
        .{ .id = 3, .world = Mat4.translateScale(0.0, 0.4, -7.2, 1.35, 1.35, 1.35), .tint = Vec3.init(0.92, 0.96, 0.90) },
    };

    const width: u32 = 128;
    const height: u32 = 96;
    var vb = try rast.VisBuffer.init(alloc, width, height);
    var grid = try bin.TileBinGrid.init(alloc, width, height, 24000, 48000);

    var bin_stats = bin.BinStats{
        .tris_submitted = 0,
        .tris_backface_culled = 0,
        .tris_subpixel_culled = 0,
        .tris_binned = 0,
        .tile_refs = 0,
    };
    var rast_stats = rast.RasterStats{
        .tiles_processed = 0,
        .quads_tested = 0,
        .pixels_stamped = 0,
        .atomic_updates = 0,
    };

    var blake3 = std.crypto.hash.Blake3.init(.{});

    const CamSpec = struct { eye: Vec3, target: Vec3 };
    const views = [2]CamSpec{
        .{ .eye = Vec3.init(0.6, 3.2, 5.4), .target = Vec3.init(0.0, 0.0, -2.0) },
        .{ .eye = Vec3.init(-4.8, 4.1, 4.2), .target = Vec3.init(0.4, 0.2, -2.5) },
    };

    const proj = Mat4.perspective(0.85, @as(f32, @floatFromInt(width)) / @as(f32, @floatFromInt(height)), 0.2, 60.0);
    var total_shaded: u64 = 0;

    for (views) |vw| {
        vb.clear();
        grid.reset();
        const view = Mat4.lookAt(vw.eye, vw.target, Vec3.init(0, 1, 0));
        const vp = proj.mul(view);

        bin.projectAndBinInstances(&mesh, &instances, vp, &grid, &bin_stats);
        rast.rasterizeTiles(&grid, &vb, &rast_stats);
        total_shaded += resolve.resolveVisibilityBuffer(&mesh, &instances, vp, vw.eye, &vb);

        blake3.update(vb.rgba);
        blake3.update(std.mem.sliceAsBytes(vb.vis));
    }

    blake3.update(std.mem.asBytes(&bin_stats));
    blake3.update(std.mem.asBytes(&rast_stats));
    blake3.update(std.mem.asBytes(&total_shaded));

    var digest: [32]u8 = undefined;
    blake3.final(&digest);
    return std.hash.Wyhash.hash(0x4D4943524F504F4C, &digest);
}

export fn benchmark() u64 {
    return runPipeline() catch 0;
}
