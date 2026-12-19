const std = @import("std");
const quant = @import("quant.zig");

/// RMSNorm: out[i] = (x[i] / sqrt(mean(x^2) + eps)) * weight[i]
pub fn rmsNorm(out: []f32, x: []const f32, weight: []const f32, eps: f32) void {
    const n = x.len;
    var acc: @Vector(4, f32) = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= n) : (i += 4) {
        const vx: @Vector(4, f32) = x[i..][0..4].*;
        acc += vx * vx;
    }
    var ss = acc[0] + acc[1] + acc[2] + acc[3];
    while (i < n) : (i += 1) {
        ss += x[i] * x[i];
    }
    const inv_rms: f32 = 1.0 / @sqrt(ss / @as(f32, @floatFromInt(n)) + eps);
    const vinv: @Vector(4, f32) = @splat(inv_rms);

    i = 0;
    while (i + 4 <= n) : (i += 4) {
        const vx: @Vector(4, f32) = x[i..][0..4].*;
        const vw: @Vector(4, f32) = weight[i..][0..4].*;
        out[i..][0..4].* = (vx * vinv) * vw;
    }
    while (i < n) : (i += 1) {
        out[i] = x[i] * inv_rms * weight[i];
    }
}

/// Precomputed Rotary Positional Embedding (RoPE) tables for [max_seq][head_dim / 2].
pub const RopeTable = struct {
    max_seq: usize,
    half_dim: usize,
    cos_tab: []f32,
    sin_tab: []f32,

    pub fn init(alloc: std.mem.Allocator, max_seq: usize, head_dim: usize, theta: f32) !RopeTable {
        const half_dim = head_dim / 2;
        const cos_tab = try alloc.alloc(f32, max_seq * half_dim);
        const sin_tab = try alloc.alloc(f32, max_seq * half_dim);

        for (0..half_dim) |d| {
            const exp_arg = -(@as(f32, @floatFromInt(2 * d)) / @as(f32, @floatFromInt(head_dim)));
            const freq = std.math.pow(f32, theta, exp_arg);
            for (0..max_seq) |pos| {
                const angle = @as(f32, @floatFromInt(pos)) * freq;
                const idx = pos * half_dim + d;
                cos_tab[idx] = @cos(angle);
                sin_tab[idx] = @sin(angle);
            }
        }
        return .{ .max_seq = max_seq, .half_dim = half_dim, .cos_tab = cos_tab, .sin_tab = sin_tab };
    }

    /// Apply rotary positional embedding in-place to a single attention head vector.
    pub fn applyHead(self: *const RopeTable, head: []f32, pos: usize) void {
        const base = pos * self.half_dim;
        for (0..self.half_dim) |d| {
            const c = self.cos_tab[base + d];
            const s = self.sin_tab[base + d];
            const x0 = head[2 * d];
            const x1 = head[2 * d + 1];
            head[2 * d] = x0 * c - x1 * s;
            head[2 * d + 1] = x0 * s + x1 * c;
        }
    }
};

/// Numerically stable in-place softmax.
pub fn softmaxInPlace(x: []f32) void {
    if (x.len == 0) return;
    var max_v = x[0];
    for (x[1..]) |v| {
        if (v > max_v) max_v = v;
    }
    var sum: f32 = 0.0;
    for (x) |*v| {
        const e = @exp(v.* - max_v);
        v.* = e;
        sum += e;
    }
    const inv_sum = 1.0 / sum;
    for (x) |*v| {
        v.* *= inv_sum;
    }
}

/// SwiGLU elementwise activation: out[i] = silu(gate[i]) * up[i]
pub fn swigluInPlace(out: []f32, gate: []const f32, up: []const f32) void {
    for (0..out.len) |i| {
        const g = gate[i];
        const sig = 1.0 / (1.0 + @exp(-g));
        out[i] = (g * sig) * up[i];
    }
}

/// Vector dot product using SIMD128.
pub fn dotF32(a: []const f32, b: []const f32) f32 {
    var acc: @Vector(4, f32) = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= a.len) : (i += 4) {
        const va: @Vector(4, f32) = a[i..][0..4].*;
        const vb: @Vector(4, f32) = b[i..][0..4].*;
        acc += va * vb;
    }
    var sum = acc[0] + acc[1] + acc[2] + acc[3];
    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

/// Vector axpy: dst[i] += alpha * src[i] using SIMD128.
pub fn axpyF32(dst: []f32, src: []const f32, alpha: f32) void {
    const va: @Vector(4, f32) = @splat(alpha);
    var i: usize = 0;
    while (i + 4 <= dst.len) : (i += 4) {
        const vd: @Vector(4, f32) = dst[i..][0..4].*;
        const vs: @Vector(4, f32) = src[i..][0..4].*;
        dst[i..][0..4].* = vd + va * vs;
    }
    while (i < dst.len) : (i += 1) {
        dst[i] += alpha * src[i];
    }
}

pub const ProbItem = struct {
    prob: f32,
    id: u16,
};

pub const SampleResult = struct {
    token_id: u16,
    prob: f32,
    entropy: f32,
    nucleus_size: u16,
};

fn probDesc(_: void, a: ProbItem, b: ProbItem) bool {
    if (a.prob != b.prob) return a.prob > b.prob;
    return a.id < b.id;
}

/// Temperature + repetition-penalty + Top-K + Top-P (Nucleus) Sampler.
pub fn sampleNucleus(
    logits: []f32,
    history: []const u16,
    temp: f32,
    top_p: f32,
    top_k: usize,
    rep_penalty: f32,
    items_buf: []ProbItem,
    rng: *quant.Rng,
) SampleResult {
    // 1. Apply repetition penalty on previously seen tokens
    for (history) |tok| {
        if (tok < logits.len) {
            if (logits[tok] > 0.0) {
                logits[tok] /= rep_penalty;
            } else {
                logits[tok] *= rep_penalty;
            }
        }
    }

    // 2. Apply temperature & softmax
    const inv_temp = 1.0 / temp;
    for (logits) |*l| l.* *= inv_temp;
    softmaxInPlace(logits);

    // 3. Compute Shannon entropy and prepare sort buffer
    var entropy: f32 = 0.0;
    for (logits, 0..) |p, idx| {
        if (p > 1e-12) {
            entropy -= p * @log(p);
        }
        items_buf[idx] = .{ .prob = p, .id = @intCast(idx) };
    }

    // 4. Sort descending by probability
    std.sort.pdq(ProbItem, items_buf[0..logits.len], {}, probDesc);

    // 5. Truncate to Top-K & Top-P nucleus
    const k_limit = @min(top_k, logits.len);
    var cum: f32 = 0.0;
    var nuc_n: usize = 0;
    for (0..k_limit) |i| {
        cum += items_buf[i].prob;
        nuc_n = i + 1;
        if (cum >= top_p) break;
    }

    // 6. Sample from renormalized nucleus
    const u = rng.nextF32Unit() * cum;
    var acc: f32 = 0.0;
    var chosen = items_buf[0];
    for (0..nuc_n) |i| {
        acc += items_buf[i].prob;
        if (u <= acc or i + 1 == nuc_n) {
            chosen = items_buf[i];
            break;
        }
    }

    return .{
        .token_id = chosen.id,
        .prob = chosen.prob,
        .entropy = entropy,
        .nucleus_size = @intCast(nuc_n),
    };
}
