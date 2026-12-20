const std = @import("std");

pub const BlockStats = struct {
    fast_corr: f32,
    slow_corr: f32,
    stereo_width: f32,
    mono_gain_loss_db_q8: i32,
    cancel_alert: bool,
};

const LeakyStats = struct {
    alpha: f32,
    one_minus_alpha: f32,
    lr: f32,
    ll: f32,
    rr: f32,

    pub fn init(sample_rate: f32, tau_sec: f32) LeakyStats {
        const alpha = 1.0 - std.math.exp(-1.0 / (tau_sec * sample_rate));
        return .{
            .alpha = alpha,
            .one_minus_alpha = 1.0 - alpha,
            .lr = 0.0,
            .ll = 0.0,
            .rr = 0.0,
        };
    }

    pub fn reset(self: *LeakyStats) void {
        self.lr = 0.0;
        self.ll = 0.0;
        self.rr = 0.0;
    }

    pub inline fn push(self: *LeakyStats, l: f32, r: f32) void {
        self.lr = self.lr * self.one_minus_alpha + (l * r) * self.alpha;
        self.ll = self.ll * self.one_minus_alpha + (l * l) * self.alpha;
        self.rr = self.rr * self.one_minus_alpha + (r * r) * self.alpha;
    }

    pub fn correlation(self: *const LeakyStats) f32 {
        const energy_prod = self.ll * self.rr;
        if (energy_prod <= 1e-18) return 0.0;
        const denom = @sqrt(energy_prod);
        return std.math.clamp(self.lr / denom, -1.0, 1.0);
    }
};

pub const PhaseCorrelator = struct {
    fast: LeakyStats,
    slow: LeakyStats,
    mid_acc: f32,
    side_acc: f32,
    ms_alpha: f32,
    cancel_hold_blocks: u32,
    total_cancel_events: u32,
    min_corr: f32,
    max_corr: f32,

    pub fn init(sample_rate: f32) PhaseCorrelator {
        const ms_alpha = 1.0 - std.math.exp(-1.0 / (0.08 * sample_rate));
        return .{
            .fast = LeakyStats.init(sample_rate, 0.025),
            .slow = LeakyStats.init(sample_rate, 0.280),
            .mid_acc = 0.0,
            .side_acc = 0.0,
            .ms_alpha = ms_alpha,
            .cancel_hold_blocks = 0,
            .total_cancel_events = 0,
            .min_corr = 1.0,
            .max_corr = -1.0,
        };
    }

    pub fn reset(self: *PhaseCorrelator) void {
        self.fast.reset();
        self.slow.reset();
        self.mid_acc = 0.0;
        self.side_acc = 0.0;
        self.cancel_hold_blocks = 0;
        self.total_cancel_events = 0;
        self.min_corr = 1.0;
        self.max_corr = -1.0;
    }

    pub fn processBlock(self: *PhaseCorrelator, left: []const f32, right: []const f32) BlockStats {
        const inv_sqrt2: f32 = 0.7071067811865475;
        const one_minus_ms = 1.0 - self.ms_alpha;

        for (left, right) |l, r| {
            self.fast.push(l, r);
            self.slow.push(l, r);

            const m = (l + r) * inv_sqrt2;
            const s = (l - r) * inv_sqrt2;
            self.mid_acc = self.mid_acc * one_minus_ms + (m * m) * self.ms_alpha;
            self.side_acc = self.side_acc * one_minus_ms + (s * s) * self.ms_alpha;
        }

        const fc = self.fast.correlation();
        const sc = self.slow.correlation();
        if (fc < self.min_corr) self.min_corr = fc;
        if (fc > self.max_corr) self.max_corr = fc;

        const total_ms = self.mid_acc + self.side_acc;
        const width: f32 = if (total_ms > 1e-18)
            @sqrt(std.math.clamp(self.side_acc / total_ms, 0.0, 1.0))
        else
            0.0;

        // Approximate mono fold-down power ratio relative to stereo sum:
        // E[(L+R)^2 / 2] / E[L^2 + R^2] = mid_acc / (mid_acc + side_acc)
        const mono_ratio: f32 = if (total_ms > 1e-18)
            std.math.clamp(self.mid_acc / total_ms, 1e-6, 1.0)
        else
            1.0;
        const db_loss = 10.0 * std.math.log10(mono_ratio);
        const db_q8: i32 = @intFromFloat(std.math.clamp(db_loss * 256.0, -32768.0, 32767.0));

        const active_energy = (self.fast.ll + self.fast.rr) > 1e-6;
        const cancel_cond = active_energy and (sc < -0.20 or fc < -0.45);
        if (cancel_cond) {
            if (self.cancel_hold_blocks == 0) {
                self.total_cancel_events += 1;
            }
            self.cancel_hold_blocks = 4;
        } else if (self.cancel_hold_blocks > 0) {
            self.cancel_hold_blocks -= 1;
        }

        return .{
            .fast_corr = fc,
            .slow_corr = sc,
            .stereo_width = width,
            .mono_gain_loss_db_q8 = db_q8,
            .cancel_alert = self.cancel_hold_blocks > 0,
        };
    }
};
