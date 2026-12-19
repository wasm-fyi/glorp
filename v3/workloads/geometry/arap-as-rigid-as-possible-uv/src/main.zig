const std = @import("std");
const math3d = @import("math3d.zig");
const mesh_mod = @import("mesh.zig");
const init_uv = @import("init_uv.zig");
const arap = @import("arap.zig");

const Vec2 = math3d.Vec2;

// 16 MiB static Memory64 workspace reset on every benchmark() invocation for 100% idempotence
var workspace: [16 * 1024 * 1024]u8 align(16) = undefined;

inline fn quantizeF64(v: f64, scale: f64) i64 {
    return @intFromFloat(@round(v * scale));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&workspace);
    const alloc = fba.allocator();

    var hasher = std.hash.XxHash64.init(0xA8A9_2026_0001_3D2D);

    const cases = [_]struct {
        kind: mesh_mod.SurfaceKind,
        grid_n: usize,
        max_iters: u32,
    }{
        .{ .kind = .bumpy_dome, .grid_n = 32, .max_iters = 16 },
        .{ .kind = .hyperbolic_saddle, .grid_n = 28, .max_iters = 16 },
        .{ .kind = .organic_peaks, .grid_n = 26, .max_iters = 16 },
    };

    for (cases) |c| {
        // Reset arena per mesh so peak Memory64 footprint stays compact and deterministic
        fba.reset();

        const m = mesh_mod.generateGridMesh(alloc, c.kind, c.grid_n) catch return 0xDEAD_0001;
        const uv = init_uv.computeTutteInitUV(alloc, &m) catch return 0xDEAD_0002;

        // Pin center vertex (grid_n/2, grid_n/2) to anchor translation
        const pin_vid = (c.grid_n / 2) * c.grid_n + (c.grid_n / 2);
        const metrics = arap.solveArap(alloc, &m, uv, pin_vid, c.max_iters) catch return 0xDEAD_0003;

        // Strict geometric sanity invariants:
        // 1. Zero flipped triangles in final UV chart
        if (metrics.flipped_tris != 0) return 0xDEAD_0004;
        // 2. ARAP strictly reduced isometric energy vs Tutte initialization
        if (metrics.final_energy >= metrics.initial_energy) return 0xDEAD_0005;
        // 3. Area ratio close to 1.0 (isometric preservation)
        if (metrics.area_ratio < 0.75 or metrics.area_ratio > 1.25) return 0xDEAD_0006;

        // Hash deterministic quantized UV coordinates + quality diagnostics
        var min_u: f64 = 1e30;
        var max_u: f64 = -1e30;
        var min_v: f64 = 1e30;
        var max_v: f64 = -1e30;
        for (uv) |p| {
            if (p.x < min_u) min_u = p.x;
            if (p.x > max_u) max_u = p.x;
            if (p.y < min_v) min_v = p.y;
            if (p.y > max_v) max_v = p.y;
            const qu = quantizeF64(p.x, 1e6);
            const qv = quantizeF64(p.y, 1e6);
            hasher.update(std.mem.asBytes(&qu));
            hasher.update(std.mem.asBytes(&qv));
        }

        const q_init_e = quantizeF64(metrics.initial_energy, 1e6);
        const q_final_e = quantizeF64(metrics.final_energy, 1e6);
        const q_iso = quantizeF64(metrics.isometric_l2, 1e6);
        const q_conf = quantizeF64(metrics.mean_conformal, 1e6);
        const q_maxs = quantizeF64(metrics.max_stretch, 1e6);
        const q_area = quantizeF64(metrics.area_ratio, 1e6);
        const q_bbox = quantizeF64((max_u - min_u) * (max_v - min_v), 1e6);
        const nnz_u64: u64 = @intCast(metrics.nnz_l);

        hasher.update(std.mem.asBytes(&q_init_e));
        hasher.update(std.mem.asBytes(&q_final_e));
        hasher.update(std.mem.asBytes(&q_iso));
        hasher.update(std.mem.asBytes(&q_conf));
        hasher.update(std.mem.asBytes(&q_maxs));
        hasher.update(std.mem.asBytes(&q_area));
        hasher.update(std.mem.asBytes(&q_bbox));
        hasher.update(std.mem.asBytes(&metrics.iterations_run));
        hasher.update(std.mem.asBytes(&nnz_u64));
    }

    return hasher.final();
}
