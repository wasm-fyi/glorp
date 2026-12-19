const std = @import("std");
const scene = @import("hdr_scene.zig");

const Vec4 = scene.Vec4;
const W = scene.W;
const H = scene.H;

pub const MipChain = struct {
    m0: [64 * 48]Vec4,
    m1: [32 * 24]Vec4,
    m2: [16 * 12]Vec4,
    m3: [8 * 6]Vec4,
    tmp0: [64 * 48]Vec4,
    flare: [64 * 48]Vec4,
};

inline fn karisWeight(c: Vec4) f32 {
    return 1.0 / (1.0 + scene.luminance(c));
}

inline fn softThreshold(c: Vec4, thresh: f32, knee: f32) Vec4 {
    const br = @max(c[0], @max(c[1], c[2]));
    var rq = br - thresh + knee;
    rq = std.math.clamp(rq, 0.0, 2.0 * knee);
    rq = (rq * rq) / (4.0 * knee + 1e-5);
    const w = @max(rq, br - thresh) / @max(br, 1e-5);
    return c * scene.splat4(@max(w, 0.0));
}

fn sampleClamped(src: []const Vec4, w: usize, h: usize, x: isize, y: isize) Vec4 {
    const cx: usize = @intCast(std.math.clamp(x, 0, @as(isize, @intCast(w)) - 1));
    const cy: usize = @intCast(std.math.clamp(y, 0, @as(isize, @intCast(h)) - 1));
    return src[cy * w + cx];
}

pub fn sampleBilinear(src: []const Vec4, w: usize, h: usize, u: f32, v: f32) Vec4 {
    const cu = std.math.clamp(u, 0.0, 0.9999);
    const cv = std.math.clamp(v, 0.0, 0.9999);
    const fx = cu * @as(f32, @floatFromInt(w)) - 0.5;
    const fy = cv * @as(f32, @floatFromInt(h)) - 0.5;
    const x0: isize = @intFromFloat(@floor(fx));
    const y0: isize = @intFromFloat(@floor(fy));
    const tx = fx - @as(f32, @floatFromInt(x0));
    const ty = fy - @as(f32, @floatFromInt(y0));

    const c00 = sampleClamped(src, w, h, x0, y0);
    const c10 = sampleClamped(src, w, h, x0 + 1, y0);
    const c01 = sampleClamped(src, w, h, x0, y0 + 1);
    const c11 = sampleClamped(src, w, h, x0 + 1, y0 + 1);

    const a = c00 + (c10 - c00) * scene.splat4(tx);
    const b = c01 + (c11 - c01) * scene.splat4(tx);
    return a + (b - a) * scene.splat4(ty);
}

fn downsampleBox(src: []const Vec4, sw: usize, sh: usize, dst: []Vec4, dw: usize, dh: usize) void {
    for (0..dh) |y| {
        const sy: isize = @intCast(y * 2);
        for (0..dw) |x| {
            const sx: isize = @intCast(x * 2);
            const a = sampleClamped(src, sw, sh, sx, sy);
            const b = sampleClamped(src, sw, sh, sx + 1, sy);
            const c = sampleClamped(src, sw, sh, sx, sy + 1);
            const d = sampleClamped(src, sw, sh, sx + 1, sy + 1);
            dst[y * dw + x] = (a + b + c + d) * scene.splat4(0.25);
        }
    }
}

fn blurSeparable5(buf: []Vec4, tmp: []Vec4, w: usize, h: usize) void {
    const weights = [3]f32{ 0.38774, 0.24477, 0.06136 };
    // Horizontal
    for (0..h) |y| {
        const iy: isize = @intCast(y);
        for (0..w) |x| {
            const ix: isize = @intCast(x);
            var sum = sampleClamped(buf, w, h, ix, iy) * scene.splat4(weights[0]);
            sum += (sampleClamped(buf, w, h, ix - 1, iy) + sampleClamped(buf, w, h, ix + 1, iy)) * scene.splat4(weights[1]);
            sum += (sampleClamped(buf, w, h, ix - 2, iy) + sampleClamped(buf, w, h, ix + 2, iy)) * scene.splat4(weights[2]);
            tmp[y * w + x] = sum;
        }
    }
    // Vertical
    for (0..h) |y| {
        const iy: isize = @intCast(y);
        for (0..w) |x| {
            const ix: isize = @intCast(x);
            var sum = sampleClamped(tmp, w, h, ix, iy) * scene.splat4(weights[0]);
            sum += (sampleClamped(tmp, w, h, ix, iy - 1) + sampleClamped(tmp, w, h, ix, iy + 1)) * scene.splat4(weights[1]);
            sum += (sampleClamped(tmp, w, h, ix, iy - 2) + sampleClamped(tmp, w, h, ix, iy + 2)) * scene.splat4(weights[2]);
            buf[y * w + x] = sum;
        }
    }
}

fn upsampleTentAdd(src: []const Vec4, sw: usize, sh: usize, dst: []Vec4, dw: usize, dh: usize, scale: f32) void {
    const fdw: f32 = @floatFromInt(dw);
    const fdh: f32 = @floatFromInt(dh);
    const dx: f32 = 1.0 / @as(f32, @floatFromInt(sw));
    const dy: f32 = 1.0 / @as(f32, @floatFromInt(sh));
    for (0..dh) |y| {
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / fdh;
        for (0..dw) |x| {
            const u = (@as(f32, @floatFromInt(x)) + 0.5) / fdw;
            const c = (sampleBilinear(src, sw, sh, u - dx, v - dy) +
                sampleBilinear(src, sw, sh, u + dx, v - dy) +
                sampleBilinear(src, sw, sh, u - dx, v + dy) +
                sampleBilinear(src, sw, sh, u + dx, v + dy) +
                sampleBilinear(src, sw, sh, u, v - dy) * scene.splat4(2.0) +
                sampleBilinear(src, sw, sh, u, v + dy) * scene.splat4(2.0) +
                sampleBilinear(src, sw, sh, u - dx, v) * scene.splat4(2.0) +
                sampleBilinear(src, sw, sh, u + dx, v) * scene.splat4(2.0) +
                sampleBilinear(src, sw, sh, u, v) * scene.splat4(4.0)) * scene.splat4(1.0 / 16.0);
            dst[y * dw + x] += c * scene.splat4(scale);
        }
    }
}

pub fn buildBloomAndFlare(hdr: *const [scene.PIXELS]Vec4, chain: *MipChain) f32 {
    // 1. Bright-pass Karis downsample into 64x48 mip 0
    for (0..48) |y| {
        const sy: isize = @intCast(y * 2);
        for (0..64) |x| {
            const sx: isize = @intCast(x * 2);
            const a = softThreshold(sampleClamped(hdr, W, H, sx, sy), 1.15, 0.5);
            const b = softThreshold(sampleClamped(hdr, W, H, sx + 1, sy), 1.15, 0.5);
            const c = softThreshold(sampleClamped(hdr, W, H, sx, sy + 1), 1.15, 0.5);
            const d = softThreshold(sampleClamped(hdr, W, H, sx + 1, sy + 1), 1.15, 0.5);
            const wa = karisWeight(a);
            const wb = karisWeight(b);
            const wc = karisWeight(c);
            const wd = karisWeight(d);
            const wsum = wa + wb + wc + wd + 1e-5;
            chain.m0[y * 64 + x] = (a * scene.splat4(wa) + b * scene.splat4(wb) + c * scene.splat4(wc) + d * scene.splat4(wd)) * scene.splat4(1.0 / wsum);
        }
    }

    // 2. Downsample 64x48 -> 32x24 -> 16x12 -> 8x6
    downsampleBox(&chain.m0, 64, 48, &chain.m1, 32, 24);
    downsampleBox(&chain.m1, 32, 24, &chain.m2, 16, 12);
    downsampleBox(&chain.m2, 16, 12, &chain.m3, 8, 6);

    blurSeparable5(&chain.m0, &chain.tmp0, 64, 48);
    blurSeparable5(&chain.m1, &chain.tmp0, 32, 24);
    blurSeparable5(&chain.m2, &chain.tmp0, 16, 12);
    blurSeparable5(&chain.m3, &chain.tmp0, 8, 6);

    // 3. Spectral lens-flare ghosts + diffraction halo + starburst on m1 (32x24)
    const ghost_scales = [6]f32{ 0.45, 0.85, 1.35, -0.55, -1.15, 1.80 };
    const ghost_tints = [6]Vec4{
        Vec4{ 1.0, 0.45, 0.25, 0.0 },
        Vec4{ 0.35, 0.95, 0.55, 0.0 },
        Vec4{ 0.25, 0.55, 1.10, 0.0 },
        Vec4{ 0.95, 0.80, 0.30, 0.0 },
        Vec4{ 0.55, 0.35, 1.00, 0.0 },
        Vec4{ 0.90, 0.30, 0.65, 0.0 },
    };

    for (0..48) |y| {
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / 48.0;
        for (0..64) |x| {
            const u = (@as(f32, @floatFromInt(x)) + 0.5) / 64.0;
            const ghost_vec_u = (0.5 - u);
            const ghost_vec_v = (0.5 - v);
            var flare = Vec4{ 0.0, 0.0, 0.0, 0.0 };

            // Ghosts along mirrored axis through center
            for (0..6) |gi| {
                const su = 1.0 - u + ghost_vec_u * ghost_scales[gi];
                const sv = 1.0 - v + ghost_vec_v * ghost_scales[gi];
                if (su > 0.02 and su < 0.98 and sv > 0.02 and sv < 0.98) {
                    const d = @sqrt((su - 0.5) * (su - 0.5) + (sv - 0.5) * (sv - 0.5));
                    const w = std.math.pow(f32, @max(1.0 - d / 0.72, 0.0), 3.0);
                    flare += sampleBilinear(&chain.m1, 32, 24, su, sv) * ghost_tints[gi] * scene.splat4(w * 0.22);
                }
            }

            // Diffraction halo ring
            const len = @sqrt(ghost_vec_u * ghost_vec_u + ghost_vec_v * ghost_vec_v) + 1e-5;
            const halo_u = u + (ghost_vec_u / len) * 0.32;
            const halo_v = v + (ghost_vec_v / len) * 0.32;
            if (halo_u > 0.0 and halo_u < 1.0 and halo_v > 0.0 and halo_v < 1.0) {
                const hw = std.math.pow(f32, @max(1.0 - @abs(len - 0.32) * 5.0, 0.0), 2.5);
                flare += sampleBilinear(&chain.m2, 16, 12, halo_u, halo_v) * Vec4{ 0.8, 0.9, 1.1, 0.0 } * scene.splat4(hw * 0.30);
            }

            // 6-blade aperture starburst modulation
            const ang = std.math.atan2(ghost_vec_v, ghost_vec_u);
            const star = std.math.pow(f32, @abs(std.math.cos(ang * 3.0)), 14.0) * @exp(-len * 3.5);
            flare += sampleBilinear(&chain.m2, 16, 12, u, v) * scene.splat4(star * 0.28);

            chain.flare[y * 64 + x] = flare;
        }
    }

    // 4. Progressive tent upsample m3 -> m2 -> m1 -> m0
    upsampleTentAdd(&chain.m3, 8, 6, &chain.m2, 16, 12, 0.65);
    upsampleTentAdd(&chain.m2, 16, 12, &chain.m1, 32, 24, 0.55);
    upsampleTentAdd(&chain.m1, 32, 24, &chain.m0, 64, 48, 0.45);

    var energy: f32 = 0.0;
    for (0..(64 * 48)) |i| {
        chain.m0[i] += chain.flare[i];
        energy += scene.luminance(chain.m0[i]);
    }
    return energy;
}
