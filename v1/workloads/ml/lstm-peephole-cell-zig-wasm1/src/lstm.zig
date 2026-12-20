const std = @import("std");
const gates = @import("gates.zig");

pub const Vec4 = gates.Vec4;

pub const PeepholeLstmCell = struct {
    input_dim: usize,
    hidden_dim: usize,
    wx: []f32,     // [4 * H * input_dim] (gate order: i, f, g, o)
    wh: []f32,     // [4 * H * H]
    bias: []f32,   // [4 * H]
    p_i: []f32,    // [H] input gate peephole
    p_f: []f32,    // [H] forget gate peephole
    p_o: []f32,    // [H] output gate peephole

    pub fn init(alloc: std.mem.Allocator, input_dim: usize, hidden_dim: usize, rng: *std.Random.SplitMix64) !PeepholeLstmCell {
        const g_dim = 4 * hidden_dim;
        const wx = try alloc.alloc(f32, g_dim * input_dim);
        const wh = try alloc.alloc(f32, g_dim * hidden_dim);
        const bias = try alloc.alloc(f32, g_dim);
        const p_i = try alloc.alloc(f32, hidden_dim);
        const p_f = try alloc.alloc(f32, hidden_dim);
        const p_o = try alloc.alloc(f32, hidden_dim);

        const sx = 1.0 / @sqrt(@as(f32, @floatFromInt(input_dim)));
        const sh = 0.85 / @sqrt(@as(f32, @floatFromInt(hidden_dim)));
        for (wx) |*w| {
            const u = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
            w.* = (u * 2.0 - 1.0) * sx;
        }
        for (wh) |*w| {
            const u = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
            w.* = (u * 2.0 - 1.0) * sh;
        }
        for (0..hidden_dim) |k| {
            const r0 = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
            const r1 = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
            const r2 = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
            bias[0 * hidden_dim + k] = (r0 - 0.5) * 0.1;
            // Positive forget-gate bias (+1.0) per Jozefowicz et al.
            bias[1 * hidden_dim + k] = 1.0 + (r1 - 0.5) * 0.1;
            bias[2 * hidden_dim + k] = (r2 - 0.5) * 0.1;
            bias[3 * hidden_dim + k] = (r0 - 0.5) * 0.1;

            const pi_u = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
            const pf_u = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
            const po_u = @as(f32, @floatFromInt(rng.next() >> 40)) * (1.0 / 16777216.0);
            p_i[k] = (pi_u * 2.0 - 1.0) * 0.35;
            p_f[k] = (pf_u * 2.0 - 1.0) * 0.35;
            p_o[k] = (po_u * 2.0 - 1.0) * 0.35;
        }

        return .{
            .input_dim = input_dim,
            .hidden_dim = hidden_dim,
            .wx = wx,
            .wh = wh,
            .bias = bias,
            .p_i = p_i,
            .p_f = p_f,
            .p_o = p_o,
        };
    }

    /// Execute one LSTM timestep with peephole cell connections (Gers & Schmidhuber 2000).
    pub fn step(self: *const PeepholeLstmCell, x: []const f32, h: []f32, c: []f32, pre: []f32) void {
        const H = self.hidden_dim;
        gates.fusedGateGemv(self.wx, x, self.wh, h, self.bias, pre);

        const pre_i = pre[0 * H .. 1 * H];
        const pre_f = pre[1 * H .. 2 * H];
        const pre_g = pre[2 * H .. 3 * H];
        const pre_o = pre[3 * H .. 4 * H];

        var k: usize = 0;
        while (k + 4 <= H) : (k += 4) {
            const c_prev: Vec4 = c[k..][0..4].*;
            const pi: Vec4 = self.p_i[k..][0..4].*;
            const pf: Vec4 = self.p_f[k..][0..4].*;
            const po: Vec4 = self.p_o[k..][0..4].*;

            const vi_pre: Vec4 = pre_i[k..][0..4].*;
            const vf_pre: Vec4 = pre_f[k..][0..4].*;
            const vg_pre: Vec4 = pre_g[k..][0..4].*;
            const vo_pre: Vec4 = pre_o[k..][0..4].*;

            const i_gate = gates.sigmoidVec4(vi_pre + pi * c_prev);
            const f_gate = gates.sigmoidVec4(vf_pre + pf * c_prev);
            const g_gate = gates.tanhVec4(vg_pre);

            const c_new = f_gate * c_prev + i_gate * g_gate;
            const o_gate = gates.sigmoidVec4(vo_pre + po * c_new);
            const h_new = o_gate * gates.tanhVec4(c_new);

            c[k..][0..4].* = c_new;
            h[k..][0..4].* = h_new;
        }
    }
};
