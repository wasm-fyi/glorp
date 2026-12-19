const std = @import("std");

pub const WINDOW_SIZE: usize = 30;
pub const FRAME_W: usize = 96;
pub const FRAME_H: usize = 64;
pub const FRAME_PIXELS: usize = FRAME_W * FRAME_H;

pub const TransitionKind = enum(u8) {
    none = 0,
    fade_out = 1,
    fade_in = 2,
    cross_dissolve = 3,
    hard_cut = 4,
};

pub const FrameStats = struct {
    frame_idx: u32,
    mean_luma: f64,
    var_luma: f64,
    dark_ratio: f64,
    mad_prev: f64,
};

pub const LinearFit = struct {
    slope: f64,
    intercept: f64,
    r2: f64,
};

pub const ParabolicFit = struct {
    a: f64, // t^2 coefficient
    b: f64, // t coefficient
    c: f64, // constant term
    r2: f64,
    vertex_t: f64,
};

pub const TransitionEvent = struct {
    frame_idx: u32,
    kind: TransitionKind,
    confidence_q16: u32,
    mean_slope_q16: i32,
    quad_a_q16: i32,
};

/// Sliding 30-frame circular buffer storing luma statistics.
pub const StatsRingBuffer = struct {
    entries: [WINDOW_SIZE]FrameStats = undefined,
    head: usize = 0,
    count: usize = 0,

    pub fn init() StatsRingBuffer {
        return .{};
    }

    pub fn push(self: *StatsRingBuffer, stat: FrameStats) void {
        self.entries[self.head] = stat;
        self.head = (self.head + 1) % WINDOW_SIZE;
        if (self.count < WINDOW_SIZE) {
            self.count += 1;
        }
    }

    pub fn isFull(self: *const StatsRingBuffer) bool {
        return self.count == WINDOW_SIZE;
    }

    /// Chronological access: i = 0 is oldest, i = count - 1 is newest.
    pub fn get(self: *const StatsRingBuffer, i: usize) FrameStats {
        const start = if (self.count == WINDOW_SIZE) self.head else 0;
        const idx = (start + i) % WINDOW_SIZE;
        return self.entries[idx];
    }
};

/// Compute exact luma mean, variance, dark pixel ratio (< 20), and MAD from previous frame.
pub fn computeFrameStats(
    frame_idx: u32,
    curr: []const u8,
    prev: ?[]const u8,
) FrameStats {
    var sum: u64 = 0;
    var sum_sq: u64 = 0;
    var dark_count: u32 = 0;
    var mad_sum: u64 = 0;

    if (prev) |p| {
        for (curr, p) |c, pv| {
            const c64: u64 = c;
            sum += c64;
            sum_sq += c64 * c64;
            if (c < 20) dark_count += 1;
            const diff: u64 = if (c >= pv) @as(u64, c - pv) else @as(u64, pv - c);
            mad_sum += diff;
        }
    } else {
        for (curr) |c| {
            const c64: u64 = c;
            sum += c64;
            sum_sq += c64 * c64;
            if (c < 20) dark_count += 1;
        }
    }

    const n: f64 = @floatFromInt(curr.len);
    const mean: f64 = @as(f64, @floatFromInt(sum)) / n;
    const mean_sq: f64 = @as(f64, @floatFromInt(sum_sq)) / n;
    const variance = @max(0.0, mean_sq - mean * mean);

    return .{
        .frame_idx = frame_idx,
        .mean_luma = mean,
        .var_luma = variance,
        .dark_ratio = @as(f64, @floatFromInt(dark_count)) / n,
        .mad_prev = @as(f64, @floatFromInt(mad_sum)) / n,
    };
}

/// Ordinary least squares linear regression y = slope * t + intercept over centered t.
pub fn fitLinearTrend(ring: *const StatsRingBuffer, use_mean: bool) LinearFit {
    const n = ring.count;
    if (n < 2) return .{ .slope = 0.0, .intercept = 0.0, .r2 = 0.0 };

    const nf: f64 = @floatFromInt(n);
    const t_mean: f64 = (nf - 1.0) * 0.5;

    var y_sum: f64 = 0.0;
    for (0..n) |i| {
        const st = ring.get(i);
        y_sum += if (use_mean) st.mean_luma else st.var_luma;
    }
    const y_mean = y_sum / nf;

    var s_tt: f64 = 0.0;
    var s_ty: f64 = 0.0;
    var s_yy: f64 = 0.0;
    for (0..n) |i| {
        const st = ring.get(i);
        const dt = @as(f64, @floatFromInt(i)) - t_mean;
        const dy = (if (use_mean) st.mean_luma else st.var_luma) - y_mean;
        s_tt += dt * dt;
        s_ty += dt * dy;
        s_yy += dy * dy;
    }

    if (s_tt <= 1e-12) return .{ .slope = 0.0, .intercept = y_mean, .r2 = 0.0 };

    const slope = s_ty / s_tt;
    const intercept = y_mean - slope * t_mean;
    const r2 = if (s_yy > 1e-9) @min(1.0, (s_ty * s_ty) / (s_tt * s_yy)) else 0.0;

    return .{ .slope = slope, .intercept = intercept, .r2 = r2 };
}

/// Solve 3x3 linear system A * x = rhs using partial-pivoting Gaussian elimination.
fn solve3x3(mat_in: [3][3]f64, rhs_in: [3]f64) ?[3]f64 {
    var a = mat_in;
    var b = rhs_in;

    for (0..3) |col| {
        var pivot = col;
        var max_val = @abs(a[col][col]);
        for ((col + 1)..3) |row| {
            const v = @abs(a[row][col]);
            if (v > max_val) {
                max_val = v;
                pivot = row;
            }
        }
        if (max_val < 1e-12) return null;

        if (pivot != col) {
            const tmp_row = a[col];
            a[col] = a[pivot];
            a[pivot] = tmp_row;
            const tmp_b = b[col];
            b[col] = b[pivot];
            b[pivot] = tmp_b;
        }

        const inv_diag = 1.0 / a[col][col];
        for ((col + 1)..3) |row| {
            const factor = a[row][col] * inv_diag;
            for (col..3) |k| {
                a[row][k] -= factor * a[col][k];
            }
            b[row] -= factor * b[col];
        }
    }

    var x: [3]f64 = .{ 0.0, 0.0, 0.0 };
    var idx: usize = 3;
    while (idx > 0) {
        idx -= 1;
        var s = b[idx];
        for ((idx + 1)..3) |k| {
            s -= a[idx][k] * x[k];
        }
        x[idx] = s / a[idx][idx];
    }
    return x;
}

/// Fit parabolic model var(t) = a * t^2 + b * t + c over t in [0, n-1].
pub fn fitParabolicVariance(ring: *const StatsRingBuffer) ParabolicFit {
    const n = ring.count;
    if (n < 5) return .{ .a = 0.0, .b = 0.0, .c = 0.0, .r2 = 0.0, .vertex_t = 0.0 };

    var s0: f64 = 0.0;
    var s1: f64 = 0.0;
    var s2: f64 = 0.0;
    var s3: f64 = 0.0;
    var s4: f64 = 0.0;
    var sy0: f64 = 0.0;
    var sy1: f64 = 0.0;
    var sy2: f64 = 0.0;

    for (0..n) |i| {
        const t: f64 = @floatFromInt(i);
        const t2 = t * t;
        const y = ring.get(i).var_luma;
        s0 += 1.0;
        s1 += t;
        s2 += t2;
        s3 += t2 * t;
        s4 += t2 * t2;
        sy0 += y;
        sy1 += t * y;
        sy2 += t2 * y;
    }

    const mat = [3][3]f64{
        .{ s4, s3, s2 },
        .{ s3, s2, s1 },
        .{ s2, s1, s0 },
    };
    const rhs = [3]f64{ sy2, sy1, sy0 };
    const coeffs = solve3x3(mat, rhs) orelse return .{
        .a = 0.0,
        .b = 0.0,
        .c = sy0 / s0,
        .r2 = 0.0,
        .vertex_t = 0.0,
    };

    const a = coeffs[0];
    const b = coeffs[1];
    const c = coeffs[2];

    const y_mean = sy0 / s0;
    var ss_tot: f64 = 0.0;
    var ss_res: f64 = 0.0;
    for (0..n) |i| {
        const t: f64 = @floatFromInt(i);
        const y = ring.get(i).var_luma;
        const y_hat = (a * t + b) * t + c;
        const err = y - y_hat;
        const dev = y - y_mean;
        ss_res += err * err;
        ss_tot += dev * dev;
    }

    const r2 = if (ss_tot > 1e-9) @max(0.0, 1.0 - (ss_res / ss_tot)) else 0.0;
    const vertex_t = if (@abs(a) > 1e-9) -b / (2.0 * a) else 0.0;

    return .{
        .a = a,
        .b = b,
        .c = c,
        .r2 = r2,
        .vertex_t = vertex_t,
    };
}

pub const FadeDetector = struct {
    ring: StatsRingBuffer,
    cooldown: u32,

    pub fn init() FadeDetector {
        return .{
            .ring = StatsRingBuffer.init(),
            .cooldown = 0,
        };
    }

    pub fn update(self: *FadeDetector, stat: FrameStats) TransitionEvent {
        self.ring.push(stat);
        if (self.cooldown > 0) self.cooldown -= 1;

        var ev = TransitionEvent{
            .frame_idx = stat.frame_idx,
            .kind = .none,
            .confidence_q16 = 0,
            .mean_slope_q16 = 0,
            .quad_a_q16 = 0,
        };

        // Check instantaneous hard cut via MAD spike + low multi-frame trend
        if (self.ring.count >= 4) {
            const prev_mad = self.ring.get(self.ring.count - 2).mad_prev;
            if (stat.mad_prev > 28.0 and stat.mad_prev > prev_mad * 4.0 + 12.0 and self.cooldown == 0) {
                ev.kind = .hard_cut;
                ev.confidence_q16 = 65536;
                self.cooldown = 12;
                return ev;
            }
        }

        if (!self.ring.isFull()) return ev;

        const mean_fit = fitLinearTrend(&self.ring, true);
        const var_fit = fitParabolicVariance(&self.ring);
        const first = self.ring.get(0);
        const last = self.ring.get(WINDOW_SIZE - 1);
        const mid = self.ring.get(WINDOW_SIZE / 2);

        ev.mean_slope_q16 = @intFromFloat(@max(-32768.0, @min(32767.0, mean_fit.slope * 65536.0)));
        ev.quad_a_q16 = @intFromFloat(@max(-32768.0, @min(32767.0, var_fit.a * 65536.0)));

        if (self.cooldown > 0) return ev;

        // 1. Fade-out to black: strong negative luma slope, high R^2, dropping variance, dark tail
        if (mean_fit.slope < -1.8 and mean_fit.r2 > 0.90 and
            first.var_luma > last.var_luma * 3.0 + 25.0 and last.dark_ratio > 0.55)
        {
            ev.kind = .fade_out;
            ev.confidence_q16 = @intFromFloat(@min(1.0, mean_fit.r2) * 65536.0);
            self.cooldown = 20;
            return ev;
        }

        // 2. Fade-in from black: strong positive luma slope, high R^2, rising variance, dark head
        if (mean_fit.slope > 1.8 and mean_fit.r2 > 0.90 and
            last.var_luma > first.var_luma * 3.0 + 25.0 and first.dark_ratio > 0.55)
        {
            ev.kind = .fade_in;
            ev.confidence_q16 = @intFromFloat(@min(1.0, mean_fit.r2) * 65536.0);
            self.cooldown = 20;
            return ev;
        }

        // 3. Cross-dissolve: upward-opening parabolic variance dip (a > 0) with vertex near center
        //    and midpoint variance significantly below endpoints.
        const end_min_var = @min(first.var_luma, last.var_luma);
        if (var_fit.a > 0.45 and var_fit.r2 > 0.85 and
            var_fit.vertex_t >= 7.0 and var_fit.vertex_t <= 22.0 and
            mid.var_luma < end_min_var * 0.72)
        {
            ev.kind = .cross_dissolve;
            ev.confidence_q16 = @intFromFloat(@min(1.0, var_fit.r2) * 65536.0);
            self.cooldown = 22;
            return ev;
        }

        return ev;
    }
};
