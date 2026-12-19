const std = @import("std");
const paper_mod = @import("paper.zig");
const pigment_mod = @import("pigment.zig");

const CELLS = paper_mod.CELLS;
const NUM_PIGMENTS = pigment_mod.NUM_PIGMENTS;
const PALETTE = pigment_mod.PALETTE;

pub const LayerRT = struct {
    r: f32,
    t: f32,
};

pub const GlazeCanvas = struct {
    accum_r: []f32,
    accum_t: []f32,
    rgb_out: []u8,

    pub fn init(alloc: std.mem.Allocator) !GlazeCanvas {
        const accum_r = try alloc.alloc(f32, CELLS * 3);
        const accum_t = try alloc.alloc(f32, CELLS * 3);
        const rgb_out = try alloc.alloc(u8, CELLS * 3);
        @memset(accum_r, 0.0);
        @memset(accum_t, 0.0);
        @memset(rgb_out, 0);
        return .{
            .accum_r = accum_r,
            .accum_t = accum_t,
            .rgb_out = rgb_out,
        };
    }

    /// Initializes the opaque cotton-paper optical substrate subtly modulated
    /// by paper surface height h(x,y) to reveal physical tooth in washes.
    pub fn initPaperSubstrate(self: *GlazeCanvas, paper_height: []const f32) void {
        const base_r = [3]f32{ 0.975, 0.960, 0.925 };
        for (0..CELLS) |i| {
            const tooth = 0.945 + 0.055 * paper_height[i];
            const base_idx = i * 3;
            for (0..3) |c| {
                self.accum_r[base_idx + c] = std.math.clamp(base_r[c] * tooth, 0.0, 1.0);
                self.accum_t[base_idx + c] = 0.0;
            }
        }
    }

    /// Composites a dried pigment glaze on top of the accumulated optical canvas
    /// using Kubelka-Munk (K, S) pigment mixing and two-layer optical stacking.
    pub fn compositeGlaze(self: *GlazeCanvas, deposited: *const [NUM_PIGMENTS][]f32) void {
        for (0..CELLS) |i| {
            var d_total: f32 = 0.0;
            for (0..NUM_PIGMENTS) |k| {
                d_total += deposited[k][i];
            }
            if (d_total <= 1e-5) continue;

            const base_idx = i * 3;
            for (0..3) |c| {
                var k_sum: f32 = 0.0;
                var s_sum: f32 = 0.0;
                for (0..NUM_PIGMENTS) |k| {
                    const dk = deposited[k][i];
                    k_sum += dk * PALETTE[k].k[c];
                    s_sum += dk * PALETTE[k].s[c];
                }

                const k_mix = @max(k_sum / d_total, 1e-4);
                const s_mix = @max(s_sum / d_total, 1e-4);
                const top = computeLayerRT(k_mix, s_mix, d_total * 0.85);

                const r_bot = self.accum_r[base_idx + c];
                const t_bot = self.accum_t[base_idx + c];
                const combined = compositeTopOverBottom(top.r, top.t, r_bot, t_bot);
                self.accum_r[base_idx + c] = combined.r;
                self.accum_t[base_idx + c] = combined.t;
            }
        }
    }

    /// Converts linear Kubelka-Munk reflectance into 8-bit sRGB canvas bytes.
    pub fn finalizeRgb(self: *GlazeCanvas) void {
        for (0..CELLS * 3) |i| {
            const lin = std.math.clamp(self.accum_r[i], 0.0, 1.0);
            const srgb = if (lin <= 0.0031308)
                12.92 * lin
            else
                1.055 * std.math.pow(f32, lin, 1.0 / 2.4) - 0.055;
            const scaled = std.math.clamp(srgb * 255.0 + 0.5, 0.0, 255.0);
            self.rgb_out[i] = @intFromFloat(scaled);
        }
    }
};

pub fn computeLayerRT(k_in: f32, s_in: f32, thickness: f32) LayerRT {
    if (thickness <= 1e-5) return .{ .r = 0.0, .t = 1.0 };

    const s = @max(s_in, 1e-4);
    const k = @max(k_in, 1e-4);
    const a = 1.0 + k / s;
    const b = @sqrt(@max(a * a - 1.0, 1e-8));
    const bsx = @min(b * s * thickness, 12.0);

    const e_pos = @exp(bsx);
    const e_neg = 1.0 / e_pos;
    const sinh_val = 0.5 * (e_pos - e_neg);
    const cosh_val = 0.5 * (e_pos + e_neg);

    const denom = @max(a * sinh_val + b * cosh_val, 1e-6);
    const r = std.math.clamp(sinh_val / denom, 0.0, 1.0);
    const t = std.math.clamp(b / denom, 0.0, 1.0);
    return .{ .r = r, .t = t };
}

pub fn compositeTopOverBottom(r_top: f32, t_top: f32, r_bot: f32, t_bot: f32) LayerRT {
    const denom = @max(1.0 - r_top * r_bot, 1e-5);
    const r12 = std.math.clamp(r_top + (t_top * t_top * r_bot) / denom, 0.0, 1.0);
    const t12 = std.math.clamp((t_top * t_bot) / denom, 0.0, 1.0);
    return .{ .r = r12, .t = t12 };
}
