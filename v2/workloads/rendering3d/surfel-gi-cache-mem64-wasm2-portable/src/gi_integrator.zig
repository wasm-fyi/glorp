const std = @import("std");
const m = @import("math3d.zig");
const sc = @import("scene.zig");
const cache_mod = @import("surfel_cache.zig");

const Vec3 = m.Vec3;
const F32x4 = m.F32x4;
const Scene = sc.Scene;
const SurfelCache = cache_mod.SurfelCache;
const CacheStats = cache_mod.CacheStats;

pub const Camera = struct {
    eye: Vec3,
    forward: Vec3,
    right: Vec3,
    up: Vec3,
    width: u32,
    height: u32,
    aspect: f32,
    fov_scale: f32,

    pub fn forFrame(frame: u32, width: u32, height: u32) Camera {
        const t = @as(f32, @floatFromInt(frame)) * 0.22;
        const eye = Vec3.init(0.42 * @sin(t), 1.48 + 0.06 * @cos(t), 3.45 - 0.14 * t);
        const target = Vec3.init(0.0, 0.95, -1.7);
        const forward = target.sub(eye).normalize();
        const right = forward.cross(Vec3.init(0, 1, 0)).normalize();
        const up = right.cross(forward).normalize();
        return .{
            .eye = eye,
            .forward = forward,
            .right = right,
            .up = up,
            .width = width,
            .height = height,
            .aspect = @as(f32, @floatFromInt(width)) / @as(f32, @floatFromInt(height)),
            .fov_scale = 0.72,
        };
    }

    pub fn rayDir(self: *const Camera, px: u32, py: u32) Vec3 {
        const ndc_x = (2.0 * (@as(f32, @floatFromInt(px)) + 0.5) / @as(f32, @floatFromInt(self.width)) - 1.0) * self.aspect;
        const ndc_y = 1.0 - 2.0 * (@as(f32, @floatFromInt(py)) + 0.5) / @as(f32, @floatFromInt(self.height));
        return self.forward
            .add(self.right.scale(ndc_x * self.fov_scale))
            .add(self.up.scale(ndc_y * self.fov_scale))
            .normalize();
    }
};

fn gatherSurfelsAt(
    cache: *const SurfelCache,
    pos: Vec3,
    normal: Vec3,
    cam_dist: f32,
    stats: *CacheStats,
) struct { coverage: f32, irrad: Vec3 } {
    const casc = cache.cascadeForDist(cam_dist);
    const cs = cache.cellSize(casc);
    const cx: i32 = @intFromFloat(@floor(pos.x / cs));
    const cy: i32 = @intFromFloat(@floor(pos.y / cs));
    const cz: i32 = @intFromFloat(@floor(pos.z / cs));

    var acc4: F32x4 = @splat(0.0);
    var cov_sum: f32 = 0.0;

    var dz: i32 = -1;
    while (dz <= 1) : (dz += 1) {
        var dy: i32 = -1;
        while (dy <= 1) : (dy += 1) {
            var dx: i32 = -1;
            while (dx <= 1) : (dx += 1) {
                const b = SurfelCache.hashCoords(cx + dx, cy + dy, cz + dz, casc);
                var cur = cache.buckets[b];
                while (cur >= 0) {
                    const s = &cache.surfels[@intCast(cur)];
                    cur = s.next_idx;
                    stats.hash_probes += 1;

                    const ndot = normal.dot(s.normal);
                    if (ndot <= 0.35) continue;

                    const diff = pos.sub(s.pos);
                    const d2 = diff.lenSq();
                    const r2 = s.radius * s.radius;
                    if (d2 >= r2) continue;

                    const plane_d = @abs(diff.dot(s.normal));
                    const radial = 1.0 - d2 / r2;
                    const w = radial * radial * ndot * @exp(-plane_d * 8.0);
                    if (w > 1e-4) {
                        cov_sum += radial * ndot;
                        const s4 = s.irradiance.toF32x4(1.0);
                        const w4: F32x4 = @splat(w);
                        acc4 = @mulAdd(F32x4, s4, w4, acc4);
                        stats.gather_hits += 1;
                    }
                }
            }
        }
    }

    const arr: [4]f32 = acc4;
    if (arr[3] > 1e-5) {
        const inv = 1.0 / arr[3];
        return .{ .coverage = cov_sum, .irrad = Vec3.init(arr[0] * inv, arr[1] * inv, arr[2] * inv) };
    }
    return .{ .coverage = cov_sum, .irrad = Vec3.zero() };
}

const UpdateCtx = struct {
    scene: *const Scene,
    cache: *SurfelCache,
    cam_eye: Vec3,
    rng: *m.Pcg32,
    stats: *CacheStats,
};

/// Tail-recursive surfel radiance integrator with MSME temporal filtering.
fn updateSurfelTail(ctx: *const UpdateCtx, idx: u32) void {
    if (idx >= ctx.cache.count) return;

    const s = &ctx.cache.surfels[idx];
    const onb = m.Onb.fromNormal(s.normal);
    const n_rays: u32 = 4;
    var sum_irrad = Vec3.zero();

    for (0..n_rays) |_| {
        const xi1 = ctx.rng.nextF32();
        const xi2 = ctx.rng.nextF32();
        const r = @sqrt(xi1);
        const phi = m.TAU * xi2;
        const lv = Vec3.init(r * @cos(phi), r * @sin(phi), @sqrt(@max(0.0, 1.0 - xi1)));
        const dir = onb.toWorld(lv).normalize();
        ctx.stats.gi_rays_traced += 1;

        const hit = ctx.scene.trace(s.pos.add(s.normal.scale(1e-3)), dir, 20.0);
        if (!hit.hit) {
            sum_irrad = sum_irrad.add(hit.albedo);
        } else if (hit.is_light) {
            sum_irrad = sum_irrad.add(hit.albedo.scale(0.35));
        } else {
            const direct = ctx.scene.evalDirectLight(hit.pos, hit.normal, ctx.rng);
            // Infinite-bounce feedback from existing surfel cache at secondary hit!
            const cam_d = hit.pos.sub(ctx.cam_eye).len();
            const indirect = gatherSurfelsAt(ctx.cache, hit.pos, hit.normal, cam_d, ctx.stats).irrad;
            sum_irrad = sum_irrad.add(hit.albedo.mul(direct.add(indirect.scale(0.75))));
        }
    }

    const new_irrad = sum_irrad.scale(1.0 / @as(f32, @floatFromInt(n_rays)));

    // Multi-Scale Mean Estimator (MSME) temporal blend
    if (s.age == 0) {
        s.irradiance = new_irrad;
        s.mean_short = new_irrad;
        s.mean_long = new_irrad;
        s.inconsistency = 0.25;
    } else {
        s.mean_short = s.mean_short.scale(0.65).add(new_irrad.scale(0.35));
        s.mean_long = s.mean_long.scale(0.90).add(new_irrad.scale(0.10));
        const delta = s.mean_short.sub(s.mean_long).len();
        const inc = std.math.clamp(delta * 0.5, 0.05, 0.65);
        s.inconsistency = inc;
        const alpha = @max(0.08, inc);
        s.irradiance = s.irradiance.scale(1.0 - alpha).add(new_irrad.scale(alpha));
    }
    s.age += 1;

    @call(.always_tail, updateSurfelTail, .{ ctx, idx + 1 });
}

pub fn renderSurfelGiFrame(
    scene: *const Scene,
    cam: *const Camera,
    cache: *SurfelCache,
    frame: u32,
    rng: *m.Pcg32,
    rgba_out: []u8,
    stats: *CacheStats,
) void {
    const n_px = cam.width * cam.height;

    // 1. Primary G-Buffer pass + projective Surfel spawning
    for (0..cam.height) |py_u| {
        const py: u32 = @intCast(py_u);
        for (0..cam.width) |px_u| {
            const px: u32 = @intCast(px_u);
            const dir = cam.rayDir(px, py);
            const hit = scene.trace(cam.eye, dir, 40.0);
            if (hit.hit and !hit.is_light) {
                const cov = gatherSurfelsAt(cache, hit.pos, hit.normal, hit.t, stats).coverage;
                if (cov < 0.60) {
                    if (rng.nextF32() < (1.0 - cov)) {
                        _ = cache.spawnSurfel(hit.pos, hit.normal, hit.t, frame, stats);
                    }
                } else {
                    stats.surfels_reused += 1;
                }
            }
        }
    }

    // 2. Update active surfels via tail-recursive multi-bounce GI integrator
    const uctx = UpdateCtx{
        .scene = scene,
        .cache = cache,
        .cam_eye = cam.eye,
        .rng = rng,
        .stats = stats,
    };
    updateSurfelTail(&uctx, 0);

    // 3. Final shading pass: direct NEE + spatial-hash Surfel GI gather
    for (0..cam.height) |py_u| {
        const py: u32 = @intCast(py_u);
        for (0..cam.width) |px_u| {
            const px: u32 = @intCast(px_u);
            const idx = py * cam.width + px;
            const out_off = idx * 4;
            const dir = cam.rayDir(px, py);
            const hit = scene.trace(cam.eye, dir, 40.0);

            var rad = hit.albedo;
            if (hit.hit and !hit.is_light) {
                const direct = scene.evalDirectLight(hit.pos, hit.normal, rng);
                const gi = gatherSurfelsAt(cache, hit.pos, hit.normal, hit.t, stats).irrad;
                rad = hit.albedo.mul(direct.add(gi));
            }
            if (out_off + 3 < n_px * 4) {
                rgba_out[out_off + 0] = m.tonemapU8(rad.x);
                rgba_out[out_off + 1] = m.tonemapU8(rad.y);
                rgba_out[out_off + 2] = m.tonemapU8(rad.z);
                rgba_out[out_off + 3] = 255;
            }
        }
    }
}
