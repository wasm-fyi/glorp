const std = @import("std");

pub const TEX_SIZE: usize = 128;
pub const MIP_LEVELS: usize = 8; // 128, 64, 32, 16, 8, 4, 2, 1
pub const TOTAL_TEXELS: usize = 128 * 128 + 64 * 64 + 32 * 32 + 16 * 16 + 8 * 8 + 4 * 4 + 2 * 2 + 1;

pub const Color4f = struct {
    r: f32,
    g: f32,
    b: f32,
};

pub const MipPyramid = struct {
    // Packed RGB channels stored contiguously per mip level
    data: [TOTAL_TEXELS * 3]u8,
    offsets: [MIP_LEVELS]usize,
    sizes: [MIP_LEVELS]usize,

    pub fn initProcedural(self: *MipPyramid) void {
        var off: usize = 0;
        var sz: usize = TEX_SIZE;
        for (0..MIP_LEVELS) |lvl| {
            self.offsets[lvl] = off;
            self.sizes[lvl] = sz;
            off += sz * sz * 3;
            sz = if (sz > 1) sz >> 1 else 1;
        }

        // Level 0: crisp architectural tile + brick + glowing rune grid
        const base = self.offsets[0];
        for (0..TEX_SIZE) |y| {
            for (0..TEX_SIZE) |x| {
                const checker = (((x >> 4) ^ (y >> 4)) & 1) == 1;
                const border = (x & 15) == 0 or (y & 15) == 0;
                const fine = (((x >> 2) + (y >> 2)) & 3) == 0;

                var r: u8 = if (checker) 186 else 72;
                var g: u8 = if (checker) 168 else 86;
                var b: u8 = if (checker) 142 else 118;

                if (fine) {
                    r = @intCast(@min(255, @as(u16, r) + 22));
                    g = @intCast(@min(255, @as(u16, g) + 18));
                    b = @intCast(@min(255, @as(u16, b) + 14));
                }
                if (border) {
                    r = 34;
                    g = 38;
                    b = 46;
                }
                // Diagonal accent stripe for visible affine warping / mip quality
                if ((x ^ y) < 8 or ((x + y) & 63) < 4) {
                    r = 235;
                    g = 112;
                    b = 44;
                }

                const idx = base + (y * TEX_SIZE + x) * 3;
                self.data[idx + 0] = r;
                self.data[idx + 1] = g;
                self.data[idx + 2] = b;
            }
        }

        // Generate 2x2 box-filtered mip chain
        for (1..MIP_LEVELS) |lvl| {
            const prev_sz = self.sizes[lvl - 1];
            const prev_off = self.offsets[lvl - 1];
            const cur_sz = self.sizes[lvl];
            const cur_off = self.offsets[lvl];

            for (0..cur_sz) |y| {
                for (0..cur_sz) |x| {
                    const sx = x * 2;
                    const sy = y * 2;
                    const p00 = prev_off + (sy * prev_sz + sx) * 3;
                    const p10 = prev_off + (sy * prev_sz + sx + 1) * 3;
                    const p01 = prev_off + ((sy + 1) * prev_sz + sx) * 3;
                    const p11 = prev_off + ((sy + 1) * prev_sz + sx + 1) * 3;
                    const dst = cur_off + (y * cur_sz + x) * 3;
                    for (0..3) |c| {
                        const sum: u32 = @as(u32, self.data[p00 + c]) +
                            @as(u32, self.data[p10 + c]) +
                            @as(u32, self.data[p01 + c]) +
                            @as(u32, self.data[p11 + c]);
                        self.data[dst + c] = @intCast((sum + 2) >> 2);
                    }
                }
            }
        }
    }

    pub fn sampleNearestLevel0(self: *const MipPyramid, u: f32, v: f32) Color4f {
        const fu = u - @floor(u);
        const fv = v - @floor(v);
        const ix: usize = @min(TEX_SIZE - 1, @as(usize, @intFromFloat(fu * @as(f32, @floatFromInt(TEX_SIZE)))));
        const iy: usize = @min(TEX_SIZE - 1, @as(usize, @intFromFloat(fv * @as(f32, @floatFromInt(TEX_SIZE)))));
        const idx = self.offsets[0] + (iy * TEX_SIZE + ix) * 3;
        return .{
            .r = @as(f32, @floatFromInt(self.data[idx + 0])),
            .g = @as(f32, @floatFromInt(self.data[idx + 1])),
            .b = @as(f32, @floatFromInt(self.data[idx + 2])),
        };
    }

    pub fn sampleBilinear(self: *const MipPyramid, level: usize, u: f32, v: f32) Color4f {
        const sz = self.sizes[level];
        if (sz == 1) {
            const off = self.offsets[level];
            return .{
                .r = @as(f32, @floatFromInt(self.data[off + 0])),
                .g = @as(f32, @floatFromInt(self.data[off + 1])),
                .b = @as(f32, @floatFromInt(self.data[off + 2])),
            };
        }
        const fsz: f32 = @floatFromInt(sz);
        const fu = (u - @floor(u)) * fsz - 0.5;
        const fv = (v - @floor(v)) * fsz - 0.5;
        const x0_f = @floor(fu);
        const y0_f = @floor(fv);
        const tx = fu - x0_f;
        const ty = fv - y0_f;

        const mask = sz - 1;
        const x0: usize = @intCast(@as(i32, @intFromFloat(x0_f)) & @as(i32, @intCast(mask)));
        const y0: usize = @intCast(@as(i32, @intFromFloat(y0_f)) & @as(i32, @intCast(mask)));
        const x1: usize = (x0 + 1) & mask;
        const y1: usize = (y0 + 1) & mask;

        const off = self.offsets[level];
        const p00 = off + (y0 * sz + x0) * 3;
        const p10 = off + (y0 * sz + x1) * 3;
        const p01 = off + (y1 * sz + x0) * 3;
        const p11 = off + (y1 * sz + x1) * 3;

        const w00 = (1.0 - tx) * (1.0 - ty);
        const w10 = tx * (1.0 - ty);
        const w01 = (1.0 - tx) * ty;
        const w11 = tx * ty;

        return .{
            .r = w00 * @as(f32, @floatFromInt(self.data[p00 + 0])) +
                w10 * @as(f32, @floatFromInt(self.data[p10 + 0])) +
                w01 * @as(f32, @floatFromInt(self.data[p01 + 0])) +
                w11 * @as(f32, @floatFromInt(self.data[p11 + 0])),
            .g = w00 * @as(f32, @floatFromInt(self.data[p00 + 1])) +
                w10 * @as(f32, @floatFromInt(self.data[p10 + 1])) +
                w01 * @as(f32, @floatFromInt(self.data[p01 + 1])) +
                w11 * @as(f32, @floatFromInt(self.data[p11 + 1])),
            .b = w00 * @as(f32, @floatFromInt(self.data[p00 + 2])) +
                w10 * @as(f32, @floatFromInt(self.data[p10 + 2])) +
                w01 * @as(f32, @floatFromInt(self.data[p01 + 2])) +
                w11 * @as(f32, @floatFromInt(self.data[p11 + 2])),
        };
    }

    pub fn sampleTrilinear(self: *const MipPyramid, u: f32, v: f32, lod_in: f32) Color4f {
        const max_lvl: f32 = @floatFromInt(MIP_LEVELS - 1);
        const lod = std.math.clamp(lod_in, 0.0, max_lvl);
        const l0: usize = @intFromFloat(@floor(lod));
        const l1: usize = @min(MIP_LEVELS - 1, l0 + 1);
        const frac = lod - @as(f32, @floatFromInt(l0));
        const c0 = self.sampleBilinear(l0, u, v);
        if (l0 == l1 or frac < 1e-4) return c0;
        const c1 = self.sampleBilinear(l1, u, v);
        return .{
            .r = c0.r + (c1.r - c0.r) * frac,
            .g = c0.g + (c1.g - c0.g) * frac,
            .b = c0.b + (c1.b - c0.b) * frac,
        };
    }
};
