const std = @import("std");
const m = @import("math3d.zig");
const sc = @import("scene.zig");
const csm = @import("csm.zig");

const Vec3 = m.Vec3;

var g_arena_buf: [2 * 1024 * 1024]u8 = undefined;
var g_rgb: [csm.VIEW_W * csm.VIEW_H * 3]u8 = undefined;

const RenderStats = struct {
    cascade_hits: [csm.NUM_CASCADES]u32,
    shadowed_pixels: u32,
    lit_pixels: u32,
    vis_sum: f64,
};

fn intersectSceneRay(tris: []const sc.Triangle, ro: Vec3, rd: Vec3) ?struct { t: f32, normal: Vec3, albedo: Vec3 } {
    var best_t: f32 = 220.0;
    var best_n = Vec3.new(0.0, 1.0, 0.0);
    var best_alb = Vec3.new(0.0, 0.0, 0.0);
    var hit = false;

    for (tris) |tri| {
        const e1 = Vec3.sub(tri.v1, tri.v0);
        const e2 = Vec3.sub(tri.v2, tri.v0);
        const pvec = Vec3.cross(rd, e2);
        const det = Vec3.dot(e1, pvec);
        if (@abs(det) < 1e-8) continue;
        const inv_det = 1.0 / det;
        const tvec = Vec3.sub(ro, tri.v0);
        const u = Vec3.dot(tvec, pvec) * inv_det;
        if (u < 0.0 or u > 1.0) continue;
        const qvec = Vec3.cross(tvec, e1);
        const v = Vec3.dot(rd, qvec) * inv_det;
        if (v < 0.0 or u + v > 1.0) continue;
        const t = Vec3.dot(e2, qvec) * inv_det;
        if (t > 0.1 and t < best_t) {
            best_t = t;
            best_n = if (Vec3.dot(tri.normal, rd) < 0.0) tri.normal else tri.normal.mul(-1.0);
            best_alb = tri.albedo;
            hit = true;
        }
    }
    if (!hit) return null;
    return .{ .t = best_t, .normal = best_n, .albedo = best_alb };
}

fn renderFrame(cam: m.Camera, sys: *const csm.CsmSystem, tris: []const sc.Triangle) RenderStats {
    var stats = RenderStats{
        .cascade_hits = .{ 0, 0, 0, 0 },
        .shadowed_pixels = 0,
        .lit_pixels = 0,
        .vis_sum = 0.0,
    };

    for (0..csm.VIEW_H) |py| {
        const ndc_y = 1.0 - 2.0 * (@as(f32, @floatFromInt(py)) + 0.5) / @as(f32, @floatFromInt(csm.VIEW_H));
        for (0..csm.VIEW_W) |px| {
            const ndc_x = 2.0 * (@as(f32, @floatFromInt(px)) + 0.5) / @as(f32, @floatFromInt(csm.VIEW_W)) - 1.0;
            const rd = cam.forward
                .add(cam.right.mul(ndc_x * cam.aspect * cam.tan_half_fov))
                .add(cam.up.mul(ndc_y * cam.tan_half_fov))
                .norm();

            var col: Vec3 = undefined;
            if (intersectSceneRay(tris, cam.pos, rd)) |hit| {
                const world_pos = cam.pos.add(rd.mul(hit.t));
                const view_z = cam.viewDepth(world_pos);
                var cas_idx: usize = 0;
                const vis = sys.sampleShadow(world_pos, hit.normal, view_z, px, py, &cas_idx);
                stats.cascade_hits[cas_idx] += 1;
                stats.vis_sum += @as(f64, vis);
                if (vis < 0.35) stats.shadowed_pixels += 1 else if (vis > 0.75) stats.lit_pixels += 1;

                const ndotl = @max(0.0, Vec3.dot(hit.normal, sys.light_dir));
                const amb = Vec3.new(0.20, 0.25, 0.34).mul(0.5 + 0.5 * hit.normal.y);
                const sun = Vec3.new(2.5, 2.3, 1.9).mul(ndotl * vis);
                col = hit.albedo.mulVec(amb.add(sun));
            } else {
                const sky_t = 0.5 * (rd.y + 1.0);
                col = Vec3.new(0.25, 0.38, 0.58).mul(1.0 - sky_t).add(Vec3.new(0.68, 0.82, 0.96).mul(sky_t));
            }

            const off = (py * csm.VIEW_W + px) * 3;
            g_rgb[off + 0] = tonemapByte(col.x);
            g_rgb[off + 1] = tonemapByte(col.y);
            g_rgb[off + 2] = tonemapByte(col.z);
        }
    }
    return stats;
}

inline fn tonemapByte(v: f32) u8 {
    const x = v / (1.0 + v);
    const g = std.math.pow(f32, m.clampf(x, 0.0, 1.0), 1.0 / 2.2);
    const q: i32 = @intFromFloat(g * 255.0 + 0.5);
    return @intCast(@max(0, @min(255, q)));
}

const ProbeResult = struct { ok: bool, digest: u64 };
const ProbeFn = *const fn (*const csm.CsmSystem, *const RenderStats, m.Camera) ProbeResult;

fn probeTexelSnapping(sys: *const csm.CsmSystem, stats: *const RenderStats, cam: m.Camera) ProbeResult {
    _ = stats;
    // Build a sub-texel shifted camera (shifted along light_right by 0.25 texels of cascade 0)
    const shift = cam.right.mul(sys.cascades[0].texel_world_size * 0.2);
    const cam_jitter = m.Camera.init(cam.pos.add(shift), Vec3.new(0.0, 1.8, -18.0).add(shift), 55.0, 16.0 / 9.0, 0.5, 145.0);
    const sys_j = csm.CsmSystem.init(cam_jitter, sys.light_dir, 0.65);

    var h: u64 = 14695981039346656037;
    for (0..csm.NUM_CASCADES) |c| {
        const dx = @abs(sys_j.cascades[c].min_x - sys.cascades[c].min_x);
        const dy = @abs(sys_j.cascades[c].min_y - sys.cascades[c].min_y);
        // Snapped ortho origin must move only by exact integer multiples of texel_world_size!
        const rem_x = @mod(dx + 1e-4, sys.cascades[c].texel_world_size);
        const rem_y = @mod(dy + 1e-4, sys.cascades[c].texel_world_size);
        if (rem_x > 2e-3 and rem_x < sys.cascades[c].texel_world_size - 2e-3) {
            return .{ .ok = false, .digest = 0xDEAD1001 };
        }
        if (rem_y > 2e-3 and rem_y < sys.cascades[c].texel_world_size - 2e-3) {
            return .{ .ok = false, .digest = 0xDEAD1002 };
        }
        h = std.hash.Wyhash.hash(h, std.mem.asBytes(&sys.cascades[c].depth));
    }

    const monotonic = sys.splits[0] < sys.splits[1] and sys.splits[1] < sys.splits[2] and sys.splits[2] < sys.splits[3] and sys.splits[3] < sys.splits[4];
    return .{ .ok = monotonic, .digest = h };
}

fn probeCascadeCoverage(sys: *const csm.CsmSystem, stats: *const RenderStats, cam: m.Camera) ProbeResult {
    _ = sys;
    _ = cam;
    var h: u64 = 0xCBF29CE484222325;
    var active_cascades: u32 = 0;
    for (stats.cascade_hits) |cnt| {
        if (cnt > 200) active_cascades += 1;
        h = (h ^ @as(u64, cnt)) *% 1099511628211;
    }
    h = (h ^ @as(u64, stats.shadowed_pixels)) *% 1099511628211;
    h = (h ^ @as(u64, stats.lit_pixels)) *% 1099511628211;

    // Exercise sign-extension (i8 -> i32)
    const tag_i8: i8 = @intCast(@as(i32, @intCast(stats.shadowed_pixels % 180)) - 90);
    const tag_ext: i32 = tag_i8;
    h = (h ^ @as(u64, @bitCast(@as(i64, tag_ext)))) *% 1099511628211;

    const ok = active_cascades == csm.NUM_CASCADES and stats.shadowed_pixels > 400 and stats.lit_pixels > 2000;
    return .{ .ok = ok, .digest = h };
}

fn runWorkload() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const allocator = fba.allocator();

    const cam = m.Camera.init(
        Vec3.new(0.0, 4.2, 2.5),
        Vec3.new(0.0, 1.8, -18.0),
        55.0,
        16.0 / 9.0,
        0.5,
        145.0,
    );
    const scene = try sc.Scene.build(allocator);

    var sys = csm.CsmSystem.init(cam, Vec3.new(0.78, 0.42, 0.46), 0.65);
    sys.rasterizeScene(scene.tris);

    const stats = renderFrame(cam, &sys, scene.tris);

    const probes = [2]ProbeFn{ probeTexelSnapping, probeCascadeCoverage };
    var acc: u64 = 14695981039346656037;
    for (probes, 0..) |f, i| {
        const pr = f(&sys, &stats, cam);
        if (!pr.ok) return 0xDEAD0001 +% @as(u64, @intCast(i));
        acc = (acc ^ pr.digest) *% 1099511628211;
    }

    const img_hash = std.hash.Wyhash.hash(0x43534D5F5632, &g_rgb);
    return (acc ^ img_hash) *% 1099511628211;
}

export fn benchmark() u64 {
    return runWorkload() catch 0xDEADFFFF;
}
