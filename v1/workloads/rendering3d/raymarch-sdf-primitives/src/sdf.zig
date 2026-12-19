const std = @import("std");
const Vec3 = @import("vec3.zig").Vec3;

pub const HitMat = struct {
    dist: f32,
    mat: u8,
};

pub inline fn sdSphere(p: Vec3, r: f32) f32 {
    return p.length() - r;
}

pub inline fn sdBox(p: Vec3, b: Vec3) f32 {
    const q = p.absV().sub(b);
    const out_d = q.maxS(0.0).length();
    const in_d = @min(@max(q.x, @max(q.y, q.z)), 0.0);
    return out_d + in_d;
}

pub inline fn sdRoundBox(p: Vec3, b: Vec3, r: f32) f32 {
    return sdBox(p, b) - r;
}

pub inline fn sdTorus(p: Vec3, t_major: f32, t_minor: f32) f32 {
    const pxz = @sqrt(p.x * p.x + p.z * p.z) - t_major;
    return @sqrt(pxz * pxz + p.y * p.y) - t_minor;
}

pub inline fn sdCappedCylinder(p: Vec3, h: f32, r: f32) f32 {
    const dx = @sqrt(p.x * p.x + p.z * p.z) - r;
    const dy = @abs(p.y) - h;
    const out_d = @sqrt(@max(dx, 0.0) * @max(dx, 0.0) + @max(dy, 0.0) * @max(dy, 0.0));
    const in_d = @min(@max(dx, dy), 0.0);
    return out_d + in_d;
}

pub inline fn sdOctahedron(p: Vec3, s: f32) f32 {
    const q = p.absV();
    return (q.x + q.y + q.z - s) * 0.57735027;
}

// Polynomial smooth-minimum (IQ quadratic smin)
pub inline fn smin(a: f32, b: f32, k: f32) f32 {
    const h = std.math.clamp(0.5 + 0.5 * (b - a) / k, @as(f32, 0.0), @as(f32, 1.0));
    return b + (a - b) * h - k * h * (1.0 - h);
}

pub inline fn smax(a: f32, b: f32, k: f32) f32 {
    return -smin(-a, -b, k);
}

pub inline fn opSmoothSubtraction(d1: f32, d2: f32, k: f32) f32 {
    return smax(-d1, d2, k);
}

pub inline fn opTwistY(p: Vec3, k: f32) Vec3 {
    const a = k * p.y;
    const c = @cos(a);
    const s = @sin(a);
    return .{
        .x = c * p.x - s * p.z,
        .y = p.y,
        .z = s * p.x + c * p.z,
    };
}

// Finite domain repetition on X and Z with cell spacing c
pub inline fn opRepXZLimited(p: Vec3, c: f32, lim_x: f32, lim_z: f32) Vec3 {
    const rx = std.math.clamp(@round(p.x / c), -lim_x, lim_x);
    const rz = std.math.clamp(@round(p.z / c), -lim_z, lim_z);
    return .{
        .x = p.x - c * rx,
        .y = p.y,
        .z = p.z - c * rz,
    };
}

pub fn mapScene(p: Vec3, phase: f32) HitMat {
    // Ground plane at y = -1.1
    var best = HitMat{ .dist = p.y + 1.1, .mat = 1 };

    // 1. Central twisted torus + sphere smooth-union carved by rotated box
    const center_p = p.sub(Vec3.init(0.0, 0.35, 0.0));
    const twisted = opTwistY(center_p.rotY(phase), 1.15);
    const d_torus = sdTorus(twisted.rotX(0.65), 1.05, 0.32);
    const d_core = sdSphere(center_p.sub(Vec3.init(0.0, 0.15 * @sin(phase * 2.0), 0.0)), 0.72);
    const d_merged = smin(d_torus, d_core, 0.28);
    const d_carve = sdBox(center_p.rotY(-phase * 0.7), Vec3.init(0.42, 1.35, 0.42));
    const d_sculpt = opSmoothSubtraction(d_carve, d_merged, 0.14);
    if (d_sculpt < best.dist) {
        best = .{ .dist = d_sculpt, .mat = 2 };
    }

    // 2. Repeated architectural fluted pillars in background ring
    const rep_p = opRepXZLimited(p.sub(Vec3.init(0.0, 0.1, 3.6)), 2.2, 2.0, 1.0);
    const d_cyl = sdCappedCylinder(rep_p, 1.2, 0.26);
    const d_cap = sdRoundBox(rep_p.sub(Vec3.init(0.0, 1.22, 0.0)), Vec3.init(0.30, 0.08, 0.30), 0.04);
    const d_pillar = smin(d_cyl, d_cap, 0.08);
    if (d_pillar < best.dist) {
        best = .{ .dist = d_pillar, .mat = 3 };
    }

    // 3. Floating orbiting octahedra
    const orb1 = p.sub(Vec3.init(-1.85, 0.45 + 0.2 * @cos(phase), -0.7));
    const d_oct1 = sdOctahedron(orb1.rotY(phase * 1.4), 0.52);
    if (d_oct1 < best.dist) {
        best = .{ .dist = d_oct1, .mat = 4 };
    }

    const orb2 = p.sub(Vec3.init(1.9, 0.30 + 0.18 * @sin(phase), -0.45));
    const d_oct2 = sdSphere(orb2, 0.46);
    const d_oct2_cut = sdBox(orb2.rotX(0.5), Vec3.init(0.28, 0.28, 0.65));
    const d_orb2 = opSmoothSubtraction(d_oct2_cut, d_oct2, 0.06);
    if (d_orb2 < best.dist) {
        best = .{ .dist = d_orb2, .mat = 5 };
    }

    return best;
}

// 4-tap tetrahedron finite-difference normal
pub fn calcNormal(p: Vec3, phase: f32) Vec3 {
    const eps: f32 = 0.0005;
    const k0 = Vec3.init(1.0, -1.0, -1.0);
    const k1 = Vec3.init(-1.0, -1.0, 1.0);
    const k2 = Vec3.init(-1.0, 1.0, -1.0);
    const k3 = Vec3.init(1.0, 1.0, 1.0);

    const d0 = mapScene(p.add(k0.scale(eps)), phase).dist;
    const d1 = mapScene(p.add(k1.scale(eps)), phase).dist;
    const d2 = mapScene(p.add(k2.scale(eps)), phase).dist;
    const d3 = mapScene(p.add(k3.scale(eps)), phase).dist;

    return k0.scale(d0).add(k1.scale(d1)).add(k2.scale(d2)).add(k3.scale(d3)).normalize();
}

// Improved penumbra soft shadow march
pub fn softShadow(ro: Vec3, rd: Vec3, mint: f32, maxt: f32, k: f32, phase: f32) f32 {
    var res: f32 = 1.0;
    var t: f32 = mint;
    var ph: f32 = 1e10;
    var i: u32 = 0;
    while (i < 40 and t < maxt) : (i += 1) {
        const h = mapScene(ro.add(rd.scale(t)), phase).dist;
        if (h < 0.001) return 0.0;
        const y = (h * h) / (2.0 * ph);
        const d = @sqrt(@max(0.0, h * h - y * y));
        res = @min(res, k * d / @max(1e-4, t - y));
        ph = h;
        t += std.math.clamp(h, @as(f32, 0.015), @as(f32, 0.35));
    }
    return std.math.clamp(res, @as(f32, 0.0), @as(f32, 1.0));
}

pub fn calcAO(pos: Vec3, nor: Vec3, phase: f32) f32 {
    var occ: f32 = 0.0;
    var sca: f32 = 1.0;
    var i: u32 = 0;
    while (i < 5) : (i += 1) {
        const h = 0.02 + 0.12 * @as(f32, @floatFromInt(i));
        const d = mapScene(pos.add(nor.scale(h)), phase).dist;
        occ += (h - d) * sca;
        sca *= 0.72;
    }
    return std.math.clamp(1.0 - 2.2 * occ, @as(f32, 0.0), @as(f32, 1.0));
}
