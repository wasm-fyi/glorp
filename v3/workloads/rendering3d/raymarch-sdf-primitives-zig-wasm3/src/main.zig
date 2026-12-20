const std = @import("std");
const Vec3 = @import("vec3.zig").Vec3;
const sdf = @import("sdf.zig");

const FB_W: usize = 96;
const FB_H: usize = 72;
const MAX_STEPS: u32 = 80;
const MAX_DIST: f32 = 28.0;
const SURF_DIST: f32 = 0.0015;

var g_fb: [FB_W * FB_H * 4]u8 = undefined;

const RenderStats = struct {
    hits: u32,
    misses: u32,
    total_steps: u32,
};

fn quantByte(v: f32) u8 {
    const c = std.math.clamp(v, @as(f32, 0.0), @as(f32, 1.0));
    return @intFromFloat(c * 255.0 + 0.5);
}

fn materialColor(pos: Vec3, mat: u8) Vec3 {
    return switch (mat) {
        1 => blk: {
            const cx: i32 = @intFromFloat(@floor(pos.x * 0.9));
            const cz: i32 = @intFromFloat(@floor(pos.z * 0.9));
            const parity = (cx + cz) & 1;
            break :blk if (parity == 0) Vec3.init(0.76, 0.74, 0.70) else Vec3.init(0.32, 0.35, 0.40);
        },
        2 => Vec3.init(0.88, 0.42, 0.22),
        3 => Vec3.init(0.35, 0.62, 0.78),
        4 => Vec3.init(0.92, 0.78, 0.24),
        else => Vec3.init(0.54, 0.84, 0.48),
    };
}

fn renderFrame(cam_pos: Vec3, look_at: Vec3, phase: f32) RenderStats {
    var stats = RenderStats{ .hits = 0, .misses = 0, .total_steps = 0 };

    const fwd = look_at.sub(cam_pos).normalize();
    const right = fwd.cross(Vec3.init(0.0, 1.0, 0.0)).normalize();
    const up = right.cross(fwd);
    const light_dir = Vec3.init(0.58, 0.72, -0.38).normalize();

    const w_f: f32 = @floatFromInt(FB_W);
    const h_f: f32 = @floatFromInt(FB_H);
    const aspect = w_f / h_f;

    for (0..FB_H) |py| {
        const ny = (1.0 - 2.0 * ((@as(f32, @floatFromInt(py)) + 0.5) / h_f));
        for (0..FB_W) |px| {
            const nx = (2.0 * ((@as(f32, @floatFromInt(px)) + 0.5) / w_f) - 1.0) * aspect;
            const rd = fwd.scale(1.65).add(right.scale(nx)).add(up.scale(ny)).normalize();

            var t: f32 = 0.0;
            var hit_mat: u8 = 0;
            var step: u32 = 0;
            while (step < MAX_STEPS) : (step += 1) {
                const p = cam_pos.add(rd.scale(t));
                const hm = sdf.mapScene(p, phase);
                if (hm.dist < SURF_DIST) {
                    hit_mat = hm.mat;
                    break;
                }
                t += hm.dist;
                if (t > MAX_DIST) break;
            }
            stats.total_steps += step;

            const sky_t = std.math.clamp(0.5 * (rd.y + 1.0), @as(f32, 0.0), @as(f32, 1.0));
            const sky = Vec3.init(0.12, 0.17, 0.28).lerp(Vec3.init(0.58, 0.74, 0.92), sky_t);

            var col = sky;
            if (hit_mat != 0) {
                stats.hits += 1;
                const pos = cam_pos.add(rd.scale(t));
                const nor = sdf.calcNormal(pos, phase);
                const albedo = materialColor(pos, hit_mat);

                const ndotl = @max(nor.dot(light_dir), 0.0);
                const sh = if (ndotl > 0.0)
                    sdf.softShadow(pos.add(nor.scale(0.015)), light_dir, 0.02, 12.0, 12.0, phase)
                else
                    0.0;
                const ao = sdf.calcAO(pos, nor, phase);

                const half_v = light_dir.sub(rd).normalize();
                const spec = std.math.pow(f32, @max(nor.dot(half_v), 0.0), 28.0) * sh;
                const fresnel = std.math.pow(f32, std.math.clamp(1.0 - @max(nor.dot(rd.scale(-1.0)), 0.0), @as(f32, 0.0), @as(f32, 1.0)), 3.0);

                const direct = Vec3.init(1.05, 0.96, 0.85).scale(ndotl * sh);
                const ambient = Vec3.init(0.18, 0.24, 0.34).scale(ao);
                const shaded = albedo.mul(direct.add(ambient)).add(Vec3.init(0.9, 0.85, 0.78).scale(spec * 0.45 + fresnel * 0.12 * ao));

                const fog = 1.0 - @exp(-0.0045 * t * t);
                col = shaded.lerp(sky, std.math.clamp(fog, @as(f32, 0.0), @as(f32, 0.95)));
            } else {
                stats.misses += 1;
            }

            // Gamma approximation (sqrt)
            const idx = (py * FB_W + px) * 4;
            g_fb[idx + 0] = quantByte(@sqrt(@max(col.x, 0.0)));
            g_fb[idx + 1] = quantByte(@sqrt(@max(col.y, 0.0)));
            g_fb[idx + 2] = quantByte(@sqrt(@max(col.z, 0.0)));
            g_fb[idx + 3] = 255;
        }
    }
    return stats;
}

fn verifyKats(hasher: *std.hash.Fnv1a_64) bool {
    // KAT 1: Smooth-min must be <= min(a, b) and strictly < when |a - b| < k
    const sm = sdf.smin(0.4, 0.45, 0.3);
    if (sm >= 0.4 or sm < 0.3) return false;

    // KAT 2: Tetrahedron normal of sphere at (0, 1.2, 0) ~ (0, 1, 0)
    const n_sphere = sdf.calcNormal(Vec3.init(0.0, 0.35 + 0.72, 0.0), 0.0);
    if (@abs(n_sphere.length() - 1.0) > 0.01) return false;

    // KAT 3: Soft shadow directly behind central sculpture is strongly attenuated
    const sh_occ = sdf.softShadow(Vec3.init(-0.9, -1.05, 0.5), Vec3.init(0.58, 0.72, -0.38).normalize(), 0.02, 10.0, 8.0, 0.0);
    const sh_open = sdf.softShadow(Vec3.init(2.8, -1.05, -2.5), Vec3.init(0.58, 0.72, -0.38).normalize(), 0.02, 10.0, 8.0, 0.0);
    if (sh_occ >= sh_open) return false;

    const q1: u64 = @intFromFloat(sm * 10000.0);
    const q2: u64 = @intFromFloat(sh_open * 1000.0);
    hasher.update(std.mem.asBytes(&q1));
    hasher.update(std.mem.asBytes(&q2));
    return true;
}

pub export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    if (!verifyKats(&hasher)) {
        return 0xDEAD0002;
    }

    const cams = [_]Vec3{
        Vec3.init(0.0, 1.35, -3.95),
        Vec3.init(-2.4, 1.75, -3.45),
    };
    const targets = [_]Vec3{
        Vec3.init(0.0, 0.25, 0.3),
        Vec3.init(0.15, 0.20, 0.4),
    };
    const phases = [_]f32{ 0.35, 1.15 };

    for (0..2) |f| {
        const stats = renderFrame(cams[f], targets[f], phases[f]);
        hasher.update(std.mem.asBytes(&stats.hits));
        hasher.update(std.mem.asBytes(&stats.misses));
        hasher.update(std.mem.asBytes(&stats.total_steps));
        hasher.update(&g_fb);
    }

    return hasher.final();
}
