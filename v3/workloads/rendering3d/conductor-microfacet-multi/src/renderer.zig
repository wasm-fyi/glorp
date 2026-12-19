const std = @import("std");
const m = @import("math3d.zig");
const fr = @import("fresnel.zig");
const hw = @import("heitz_walk.zig");

const Vec3 = m.Vec3;
const ONB = m.ONB;
const Rng = m.Rng;

extern "lut_mem" fn lut_mem_upload(ems_src: u64, ess_src: u64, bytes: u64) void;
extern "lut_mem" fn lut_mem_store_stat(idx: u64, val: f32) void;
extern "lut_mem" fn lut_mem_read_ems(row: u64, col: u64) f32;
extern "lut_mem" fn lut_mem_sum_ems(count: u64) f32;

pub const LutStats = extern struct {
    furnace_ms_mean: f32,
    furnace_ss_mean: f32,
    ems_lut_sum: f32,
    ems_grazing_rough: f32,
    total_walks: u64,
    total_bounces: u64,
    max_bounce_seen: u32,
    escaped_count: u32,
};

pub const RenderResult = struct {
    rgba: []u8,
    stats: LutStats,
};

/// Analytic studio HDR environment map (sky dome + warm key panel + cool rim + ground bounce)
fn sampleEnv(dir: Vec3) Vec3 {
    const d = dir.normalize();
    const up = std.math.clamp(d.y * 0.5 + 0.5, 0.0, 1.0);
    var col = Vec3.init(0.14, 0.17, 0.22).scale(1.0 - up).add(Vec3.init(0.32, 0.44, 0.64).scale(up));

    // Warm studio key softbox
    const key_dir = Vec3.init(0.58, 0.64, 0.50).normalize();
    const key_cos = @max(0.0, d.dot(key_dir));
    col = col.add(Vec3.init(4.8, 4.1, 3.3).scale(std.math.pow(f32, key_cos, 18.0)));

    // Cool cyan rim light
    const rim_dir = Vec3.init(-0.74, 0.42, -0.52).normalize();
    const rim_cos = @max(0.0, d.dot(rim_dir));
    col = col.add(Vec3.init(1.3, 2.3, 3.6).scale(std.math.pow(f32, rim_cos, 14.0)));

    // Subtle studio floor checker reflection
    if (d.y < -0.05) {
        const fx = @floor(d.x / @max(-d.y, 0.08) * 1.5);
        const fz = @floor(d.z / @max(-d.y, 0.08) * 1.5);
        const odd = @mod(fx + fz, 2.0) != 0.0;
        const fl = if (odd) Vec3.init(0.10, 0.11, 0.13) else Vec3.init(0.24, 0.25, 0.28);
        col = col.scale(0.35).add(fl.scale(0.65));
    }
    return col;
}

/// Build 64x64 single-scatter (E_ss) and multi-scatter (E_ms) GGX directional albedo LUTs,
/// upload them into secondary memory64 ($lut_slab), and run tail-recursive SIMD reduction.
fn buildDirectionalAlbedoLuts(alloc: std.mem.Allocator, stats: *LutStats) !void {
    const N: usize = 64;
    const ems = try alloc.alloc(f32, N * N);
    const ess = try alloc.alloc(f32, N * N);

    const perfect = fr.makeMaterialPreset(5);
    var rng = Rng.init(0xC0ADC7015EED1234);

    var ms_acc: f32 = 0.0;
    var ss_acc: f32 = 0.0;

    for (0..N) |iy| {
        const alpha = std.math.clamp((@as(f32, @floatFromInt(iy)) + 0.5) / @as(f32, @floatFromInt(N)), 0.04, 1.0);
        var mat = perfect;
        mat.alpha_x = alpha;
        mat.alpha_y = alpha;

        for (0..N) |ix| {
            const mu = std.math.clamp((@as(f32, @floatFromInt(ix)) + 0.5) / @as(f32, @floatFromInt(N)), 0.05, 0.995);
            const sin_t = @sqrt(@max(0.0, 1.0 - mu * mu));
            const wi = Vec3.init(sin_t, 0.0, mu);

            const samples: u32 = 6;
            var e_ms_sum: f32 = 0.0;
            var e_ss_sum: f32 = 0.0;

            for (0..samples) |_| {
                const res = hw.sampleHeitzWalk(wi, mat, &rng, 12);
                stats.total_walks += 1;
                stats.total_bounces += res.bounces;
                if (res.bounces > stats.max_bounce_seen) stats.max_bounce_seen = res.bounces;
                if (res.escaped_top) {
                    stats.escaped_count += 1;
                    const energy = res.throughput.x;
                    e_ms_sum += energy;
                    if (res.bounces == 1) e_ss_sum += energy;
                }
            }

            const idx = iy * N + ix;
            const v_ms = e_ms_sum / @as(f32, @floatFromInt(samples));
            const v_ss = e_ss_sum / @as(f32, @floatFromInt(samples));
            ems[idx] = v_ms;
            ess[idx] = v_ss;
            ms_acc += v_ms;
            ss_acc += v_ss;
        }
    }

    const inv_total = 1.0 / @as(f32, @floatFromInt(N * N));
    stats.furnace_ms_mean = ms_acc * inv_total;
    stats.furnace_ss_mean = ss_acc * inv_total;

    // Upload LUTs into secondary memory64 via memory.copy $lut_slab $m0
    lut_mem_upload(@intFromPtr(ems.ptr), @intFromPtr(ess.ptr), @as(u64, N * N * @sizeOf(f32)));
    // Query secondary memory64 with tail-recursive SIMD reduction
    stats.ems_lut_sum = lut_mem_sum_ems(@as(u64, N * N));
    stats.ems_grazing_rough = lut_mem_read_ems(63, 1);

    lut_mem_store_stat(0, stats.furnace_ms_mean);
    lut_mem_store_stat(1, stats.furnace_ss_mean);
    lut_mem_store_stat(2, stats.ems_lut_sum);
    lut_mem_store_stat(3, stats.ems_grazing_rough);
}

const Sphere = struct {
    center: Vec3,
    radius: f32,
    mat_idx: usize,
};

pub fn runMicrofacetShowcase(alloc: std.mem.Allocator) !RenderResult {
    var stats = std.mem.zeroes(LutStats);
    try buildDirectionalAlbedoLuts(alloc, &stats);

    const width: u32 = 80;
    const height: u32 = 56;
    const rgba = try alloc.alloc(u8, width * height * 4);

    // 5 spheres showcasing brushed gold, rough copper, matte aluminum, anodized titanium, frosted glass
    const spheres = [5]Sphere{
        .{ .center = Vec3.init(-2.25, 0.72, -0.35), .radius = 0.72, .mat_idx = 0 },
        .{ .center = Vec3.init(-0.75, 0.72, 0.15), .radius = 0.72, .mat_idx = 1 },
        .{ .center = Vec3.init(0.75, 0.72, 0.15), .radius = 0.72, .mat_idx = 2 },
        .{ .center = Vec3.init(2.25, 0.72, -0.35), .radius = 0.72, .mat_idx = 3 },
        .{ .center = Vec3.init(0.0, 0.56, 1.55), .radius = 0.56, .mat_idx = 4 },
    };

    const cam_pos = Vec3.init(0.0, 1.65, 4.95);
    const cam_target = Vec3.init(0.0, 0.68, 0.25);
    const fwd = cam_target.sub(cam_pos).normalize();
    const right = fwd.cross(Vec3.init(0.0, 1.0, 0.0)).normalize();
    const up = right.cross(fwd).normalize();
    const tan_half_fov: f32 = 0.42;
    const aspect: f32 = @as(f32, @floatFromInt(width)) / @as(f32, @floatFromInt(height));

    const key_dir = Vec3.init(0.58, 0.64, 0.50).normalize();
    const key_radiance = Vec3.init(3.2, 2.8, 2.3);

    var rng = Rng.init(0xA11CEDE72026);
    const spp: u32 = 6;

    var py: u32 = 0;
    while (py < height) : (py += 1) {
        var px: u32 = 0;
        while (px < width) : (px += 1) {
            var accum = Vec3.zero();

            var s: u32 = 0;
            while (s < spp) : (s += 1) {
                const u = ((@as(f32, @floatFromInt(px)) + rng.nextF32()) / @as(f32, @floatFromInt(width))) * 2.0 - 1.0;
                const v = 1.0 - ((@as(f32, @floatFromInt(py)) + rng.nextF32()) / @as(f32, @floatFromInt(height))) * 2.0;
                const rd = fwd.add(right.scale(u * aspect * tan_half_fov)).add(up.scale(v * tan_half_fov)).normalize();

                // Intersect spheres & ground plane y = 0
                var t_best: f32 = 1e20;
                var hit_idx: i32 = -1;
                for (spheres, 0..) |sp, idx| {
                    const oc = cam_pos.sub(sp.center);
                    const b = oc.dot(rd);
                    const c = oc.dot(oc) - sp.radius * sp.radius;
                    const disc = b * b - c;
                    if (disc > 0.0) {
                        const t = -b - @sqrt(disc);
                        if (t > 1e-3 and t < t_best) {
                            t_best = t;
                            hit_idx = @intCast(idx);
                        }
                    }
                }

                // Ground plane intersection
                var hit_ground = false;
                if (rd.y < -1e-4) {
                    const tg = -cam_pos.y / rd.y;
                    if (tg > 1e-3 and tg < t_best) {
                        t_best = tg;
                        hit_ground = true;
                        hit_idx = -1;
                    }
                }

                if (hit_idx >= 0) {
                    const sp = spheres[@intCast(hit_idx)];
                    const pos = cam_pos.add(rd.scale(t_best));
                    const n = pos.sub(sp.center).normalize();
                    const onb = ONB.fromNormal(n);
                    const wi = onb.toLocal(rd.neg());
                    const mat = fr.makeMaterialPreset(sp.mat_idx);

                    if (wi.z > 1e-4) {
                        // Direct key-light contribution via Heitz NEE multi-scatter BSDF evaluation
                        const wo_key = onb.toLocal(key_dir);
                        if (wo_key.z > 1e-4) {
                            const f_nee = hw.evalHeitzBSDF(wi, wo_key, mat, &rng, 2);
                            accum = accum.add(f_nee.mul(key_radiance));
                        }

                        // Indirect environment lighting via Heitz height-field random walk
                        const walk = hw.sampleHeitzWalk(wi, mat, &rng, 10);
                        stats.total_walks += 1;
                        stats.total_bounces += walk.bounces;
                        if (walk.bounces > stats.max_bounce_seen) stats.max_bounce_seen = walk.bounces;
                        if (walk.escaped_top) {
                            stats.escaped_count += 1;
                            const wo_world = onb.toWorld(walk.wo);
                            accum = accum.add(walk.throughput.mul(sampleEnv(wo_world)));
                        }
                    }
                } else if (hit_ground) {
                    const pos = cam_pos.add(rd.scale(t_best));
                    const checker = @mod(@floor(pos.x * 1.4) + @floor(pos.z * 1.4), 2.0) != 0.0;
                    var albedo = if (checker) Vec3.init(0.16, 0.17, 0.19) else Vec3.init(0.42, 0.43, 0.45);
                    // Soft contact shadow from spheres
                    var shadow: f32 = 1.0;
                    for (spheres) |sp| {
                        const to_c = sp.center.sub(pos);
                        const proj = @max(0.0, to_c.dot(key_dir));
                        const closest = pos.add(key_dir.scale(proj));
                        const dist = closest.sub(sp.center).len();
                        if (dist < sp.radius * 1.15) {
                            shadow *= std.math.clamp((dist - sp.radius * 0.7) / (sp.radius * 0.45), 0.15, 1.0);
                        }
                    }
                    const ndl = @max(0.0, key_dir.y);
                    const lit = albedo.scale(0.28 + 0.72 * ndl * shadow);
                    albedo = lit;
                    accum = accum.add(albedo);
                } else {
                    accum = accum.add(sampleEnv(rd));
                }
            }

            // ACES Filmic tone mapping + sRGB gamma
            var c = accum.scale(1.0 / @as(f32, @floatFromInt(spp)));
            c = Vec3.init(
                (c.x * (2.51 * c.x + 0.03)) / (c.x * (2.43 * c.x + 0.59) + 0.14),
                (c.y * (2.51 * c.y + 0.03)) / (c.y * (2.43 * c.y + 0.59) + 0.14),
                (c.z * (2.51 * c.z + 0.03)) / (c.z * (2.43 * c.z + 0.59) + 0.14),
            ).clamp01();

            const out_idx = (@as(usize, py) * @as(usize, width) + @as(usize, px)) * 4;
            rgba[out_idx + 0] = @intFromFloat(std.math.pow(f32, c.x, 1.0 / 2.2) * 255.0 + 0.5);
            rgba[out_idx + 1] = @intFromFloat(std.math.pow(f32, c.y, 1.0 / 2.2) * 255.0 + 0.5);
            rgba[out_idx + 2] = @intFromFloat(std.math.pow(f32, c.z, 1.0 / 2.2) * 255.0 + 0.5);
            rgba[out_idx + 3] = 255;
        }
    }

    return .{ .rgba = rgba, .stats = stats };
}
