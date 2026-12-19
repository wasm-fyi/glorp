const std = @import("std");

pub const SCENE_W: usize = 256;
pub const SCENE_H: usize = 192;
pub const SCENE_PIXELS: usize = SCENE_W * SCENE_H;

pub const MIP_COUNT: usize = 6;
pub const MIP_WIDTHS: [MIP_COUNT]usize = .{ 128, 64, 32, 16, 8, 4 };
pub const MIP_HEIGHTS: [MIP_COUNT]usize = .{ 96, 48, 24, 12, 6, 3 };
pub const TOTAL_MIP_PIXELS: usize = 128 * 96 + 64 * 48 + 32 * 24 + 16 * 12 + 8 * 6 + 4 * 3;

pub const RGBf = struct {
    r: f32,
    g: f32,
    b: f32,

    pub inline fn add(a: RGBf, b: RGBf) RGBf {
        return .{ .r = a.r + b.r, .g = a.g + b.g, .b = a.b + b.b };
    }

    pub inline fn scale(a: RGBf, s: f32) RGBf {
        return .{ .r = a.r * s, .g = a.g * s, .b = a.b * s };
    }

    pub inline fn luma(a: RGBf) f32 {
        return 0.2126 * a.r + 0.7152 * a.g + 0.0722 * a.b;
    }
};

pub const BloomPipeline = struct {
    hdr_scene: [SCENE_PIXELS]RGBf,
    ldr_out: [SCENE_PIXELS * 4]u8,
    mip_buf: [TOTAL_MIP_PIXELS]RGBf,
    mip_offsets: [MIP_COUNT]usize,
    total_bloom_energy: f64,

    pub fn initOffsets(self: *BloomPipeline) void {
        var off: usize = 0;
        for (0..MIP_COUNT) |i| {
            self.mip_offsets[i] = off;
            off += MIP_WIDTHS[i] * MIP_HEIGHTS[i];
        }
    }

    pub inline fn softThreshold(c: RGBf, threshold: f32, knee: f32) RGBf {
        const br = @max(c.r, @max(c.g, c.b));
        if (br <= 1e-6) return .{ .r = 0, .g = 0, .b = 0 };
        var soft = br - threshold + knee;
        soft = std.math.clamp(soft, 0.0, 2.0 * knee);
        soft = (soft * soft) / (4.0 * knee + 1e-5);
        const contrib = @max(soft, br - threshold) / @max(br, 1e-5);
        const factor = @max(0.0, contrib);
        return c.scale(factor);
    }

    pub inline fn karisAverage4(c0: RGBf, c1: RGBf, c2: RGBf, c3: RGBf) RGBf {
        const w0 = 1.0 / (1.0 + c0.luma());
        const w1 = 1.0 / (1.0 + c1.luma());
        const w2 = 1.0 / (1.0 + c2.luma());
        const w3 = 1.0 / (1.0 + c3.luma());
        const inv_w = 1.0 / (w0 + w1 + w2 + w3);
        return .{
            .r = (c0.r * w0 + c1.r * w1 + c2.r * w2 + c3.r * w3) * inv_w,
            .g = (c0.g * w0 + c1.g * w1 + c2.g * w2 + c3.g * w3) * inv_w,
            .b = (c0.b * w0 + c1.b * w1 + c2.b * w2 + c3.b * w3) * inv_w,
        };
    }

    inline fn sampleMipClamped(self: *const BloomPipeline, lvl: usize, x_in: isize, y_in: isize) RGBf {
        const w: isize = @intCast(MIP_WIDTHS[lvl]);
        const h: isize = @intCast(MIP_HEIGHTS[lvl]);
        const x: usize = @intCast(std.math.clamp(x_in, 0, w - 1));
        const y: usize = @intCast(std.math.clamp(y_in, 0, h - 1));
        return self.mip_buf[self.mip_offsets[lvl] + y * MIP_WIDTHS[lvl] + x];
    }

    inline fn sampleMipBilinear(self: *const BloomPipeline, lvl: usize, u: f32, v: f32) RGBf {
        const fw: f32 = @floatFromInt(MIP_WIDTHS[lvl]);
        const fh: f32 = @floatFromInt(MIP_HEIGHTS[lvl]);
        const fx = std.math.clamp(u * fw - 0.5, 0.0, fw - 1.001);
        const fy = std.math.clamp(v * fh - 0.5, 0.0, fh - 1.001);
        const x0: isize = @intFromFloat(@floor(fx));
        const y0: isize = @intFromFloat(@floor(fy));
        const tx = fx - @as(f32, @floatFromInt(x0));
        const ty = fy - @as(f32, @floatFromInt(y0));

        const c00 = self.sampleMipClamped(lvl, x0, y0);
        const c10 = self.sampleMipClamped(lvl, x0 + 1, y0);
        const c01 = self.sampleMipClamped(lvl, x0, y0 + 1);
        const c11 = self.sampleMipClamped(lvl, x0 + 1, y0 + 1);

        const w00 = (1.0 - tx) * (1.0 - ty);
        const w10 = tx * (1.0 - ty);
        const w01 = (1.0 - tx) * ty;
        const w11 = tx * ty;
        return .{
            .r = c00.r * w00 + c10.r * w10 + c01.r * w01 + c11.r * w11,
            .g = c00.g * w00 + c10.g * w10 + c01.g * w01 + c11.g * w11,
            .b = c00.b * w00 + c10.b * w10 + c01.b * w01 + c11.b * w11,
        };
    }

    pub fn run(self: *BloomPipeline, threshold: f32, knee: f32, bloom_intensity: f32) void {
        // 1. Prefilter + Karis-averaged 2x2 downsample from full-res HDR -> mip[0] (128x96)
        const m0_w = MIP_WIDTHS[0];
        const m0_h = MIP_HEIGHTS[0];
        const m0_off = self.mip_offsets[0];
        for (0..m0_h) |y| {
            const sy = y * 2;
            for (0..m0_w) |x| {
                const sx = x * 2;
                const p00 = softThreshold(self.hdr_scene[sy * SCENE_W + sx], threshold, knee);
                const p10 = softThreshold(self.hdr_scene[sy * SCENE_W + sx + 1], threshold, knee);
                const p01 = softThreshold(self.hdr_scene[(sy + 1) * SCENE_W + sx], threshold, knee);
                const p11 = softThreshold(self.hdr_scene[(sy + 1) * SCENE_W + sx + 1], threshold, knee);
                self.mip_buf[m0_off + y * m0_w + x] = karisAverage4(p00, p10, p01, p11);
            }
        }

        // 2. Dual-Kawase 5-tap downsample chain (mip[0] -> mip[5])
        for (0..MIP_COUNT - 1) |lvl| {
            const dst_lvl = lvl + 1;
            const dw = MIP_WIDTHS[dst_lvl];
            const dh = MIP_HEIGHTS[dst_lvl];
            const doff = self.mip_offsets[dst_lvl];
            const inv_sw: f32 = 1.0 / @as(f32, @floatFromInt(MIP_WIDTHS[lvl]));
            const inv_sh: f32 = 1.0 / @as(f32, @floatFromInt(MIP_HEIGHTS[lvl]));
            const inv_dw: f32 = 1.0 / @as(f32, @floatFromInt(dw));
            const inv_dh: f32 = 1.0 / @as(f32, @floatFromInt(dh));

            for (0..dh) |y| {
                const v = (@as(f32, @floatFromInt(y)) + 0.5) * inv_dh;
                for (0..dw) |x| {
                    const u = (@as(f32, @floatFromInt(x)) + 0.5) * inv_dw;
                    const center = self.sampleMipBilinear(lvl, u, v);
                    const tl = self.sampleMipBilinear(lvl, u - inv_sw, v - inv_sh);
                    const tr = self.sampleMipBilinear(lvl, u + inv_sw, v - inv_sh);
                    const bl = self.sampleMipBilinear(lvl, u - inv_sw, v + inv_sh);
                    const br = self.sampleMipBilinear(lvl, u + inv_sw, v + inv_sh);

                    self.mip_buf[doff + y * dw + x] = .{
                        .r = center.r * 0.5 + (tl.r + tr.r + bl.r + br.r) * 0.125,
                        .g = center.g * 0.5 + (tl.g + tr.g + bl.g + br.g) * 0.125,
                        .b = center.b * 0.5 + (tl.b + tr.b + bl.b + br.b) * 0.125,
                    };
                }
            }
        }

        // 3. Dual-Kawase 8-tap tent upsample & additive accumulate (mip[5] -> mip[0])
        var lvl_i: isize = @intCast(MIP_COUNT - 2);
        while (lvl_i >= 0) : (lvl_i -= 1) {
            const dst_lvl: usize = @intCast(lvl_i);
            const src_lvl = dst_lvl + 1;
            const dw = MIP_WIDTHS[dst_lvl];
            const dh = MIP_HEIGHTS[dst_lvl];
            const doff = self.mip_offsets[dst_lvl];
            const inv_sw: f32 = 1.0 / @as(f32, @floatFromInt(MIP_WIDTHS[src_lvl]));
            const inv_sh: f32 = 1.0 / @as(f32, @floatFromInt(MIP_HEIGHTS[src_lvl]));
            const inv_dw: f32 = 1.0 / @as(f32, @floatFromInt(dw));
            const inv_dh: f32 = 1.0 / @as(f32, @floatFromInt(dh));

            for (0..dh) |y| {
                const v = (@as(f32, @floatFromInt(y)) + 0.5) * inv_dh;
                for (0..dw) |x| {
                    const u = (@as(f32, @floatFromInt(x)) + 0.5) * inv_dw;
                    const hp_x = inv_sw;
                    const hp_y = inv_sh;

                    const s0 = self.sampleMipBilinear(src_lvl, u - hp_x * 2.0, v);
                    const s1 = self.sampleMipBilinear(src_lvl, u + hp_x * 2.0, v);
                    const s2 = self.sampleMipBilinear(src_lvl, u, v - hp_y * 2.0);
                    const s3 = self.sampleMipBilinear(src_lvl, u, v + hp_y * 2.0);

                    const d0 = self.sampleMipBilinear(src_lvl, u - hp_x, v - hp_y);
                    const d1 = self.sampleMipBilinear(src_lvl, u + hp_x, v - hp_y);
                    const d2 = self.sampleMipBilinear(src_lvl, u - hp_x, v + hp_y);
                    const d3 = self.sampleMipBilinear(src_lvl, u + hp_x, v + hp_y);

                    const up = RGBf{
                        .r = (s0.r + s1.r + s2.r + s3.r + 2.0 * (d0.r + d1.r + d2.r + d3.r)) * (1.0 / 12.0),
                        .g = (s0.g + s1.g + s2.g + s3.g + 2.0 * (d0.g + d1.g + d2.g + d3.g)) * (1.0 / 12.0),
                        .b = (s0.b + s1.b + s2.b + s3.b + 2.0 * (d0.b + d1.b + d2.b + d3.b)) * (1.0 / 12.0),
                    };
                    const cur = self.mip_buf[doff + y * dw + x];
                    self.mip_buf[doff + y * dw + x] = .{
                        .r = cur.r * 0.55 + up.r * 0.65,
                        .g = cur.g * 0.55 + up.g * 0.65,
                        .b = cur.b * 0.55 + up.b * 0.65,
                    };
                }
            }
        }

        // 4. Composite mip[0] bloom onto full-res HDR + ACES filmic tone mapping + sRGB encode
        var energy: f64 = 0.0;
        const inv_w: f32 = 1.0 / @as(f32, @floatFromInt(SCENE_W));
        const inv_h: f32 = 1.0 / @as(f32, @floatFromInt(SCENE_H));
        for (0..SCENE_H) |y| {
            const v = (@as(f32, @floatFromInt(y)) + 0.5) * inv_h;
            for (0..SCENE_W) |x| {
                const u = (@as(f32, @floatFromInt(x)) + 0.5) * inv_w;
                const idx = y * SCENE_W + x;
                const base = self.hdr_scene[idx];
                const bloom = self.sampleMipBilinear(0, u, v);
                energy += @as(f64, bloom.luma());

                const hdr = RGBf{
                    .r = base.r + bloom.r * bloom_intensity,
                    .g = base.g + bloom.g * bloom_intensity,
                    .b = base.b + bloom.b * bloom_intensity,
                };

                self.ldr_out[idx * 4 + 0] = acesToSrgbByte(hdr.r);
                self.ldr_out[idx * 4 + 1] = acesToSrgbByte(hdr.g);
                self.ldr_out[idx * 4 + 2] = acesToSrgbByte(hdr.b);
                self.ldr_out[idx * 4 + 3] = 255;
            }
        }
        self.total_bloom_energy = energy;
    }

    inline fn acesToSrgbByte(x_in: f32) u8 {
        const x = @max(0.0, x_in);
        const mapped = std.math.clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
        // Fast sRGB gamma approximation sqrt(x) * ... or x^(1/2.2) via @sqrt
        const srgb = if (mapped <= 0.0031308) mapped * 12.92 else 1.055 * std.math.pow(f32, mapped, 1.0 / 2.4) - 0.055;
        return @intFromFloat(std.math.clamp(srgb * 255.0 + 0.5, 0.0, 255.0));
    }
};
