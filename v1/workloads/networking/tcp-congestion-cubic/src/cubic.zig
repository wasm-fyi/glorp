const std = @import("std");
const rtt_filter = @import("rtt_filter.zig");
const hystart = @import("hystart.zig");

/// RFC 9438 TCP CUBIC + RFC 9406 HyStart++ Congestion Controller.
pub const CubicController = struct {
    pub const BETA_CUBIC: f64 = 0.7;
    pub const C_FACTOR: f64 = 0.4;
    pub const SMSS_BYTES: f64 = 1460.0;
    pub const INIT_CWND_SEGS: f64 = 10.0;

    cwnd_segs: f64 = INIT_CWND_SEGS,
    ssthresh_segs: f64 = 1000.0,
    w_max: f64 = 0.0,
    w_last_max: f64 = 0.0,
    k_sec: f64 = 0.0,
    epoch_start_us: u64 = 0,
    has_epoch: bool = false,
    w_est: f64 = 0.0,
    origin_point: f64 = 0.0,

    rtt_min: rtt_filter.RttMinFilter,
    hs: hystart.HyStartState,

    next_send_seq: u64 = 10,
    acked_seq: u64 = 0,
    total_acked_segs: u64 = 0,
    loss_events: u32 = 0,
    fast_conv_events: u32 = 0,
    rto_events: u32 = 0,
    reno_friendly_ticks: u32 = 0,
    cubic_concave_ticks: u32 = 0,
    cubic_convex_ticks: u32 = 0,

    pub fn init() CubicController {
        return .{
            .rtt_min = rtt_filter.RttMinFilter.init(10_000_000),
            .hs = hystart.HyStartState.init(10),
        };
    }

    /// RFC 9438 Section 4.2: K = cbrt(W_max * (1 - beta_cubic) / C)
    pub fn computeK(w_max_segs: f64) f64 {
        if (w_max_segs <= 0.0) return 0.0;
        return std.math.cbrt(w_max_segs * (1.0 - BETA_CUBIC) / C_FACTOR);
    }

    /// RFC 9438 Eq. 1: W_cubic(t) = C * (t - K)^3 + W_max
    pub fn wCubic(t_sec: f64, k_sec: f64, w_max_segs: f64) f64 {
        const dt = t_sec - k_sec;
        return C_FACTOR * dt * dt * dt + w_max_segs;
    }

    /// RFC 9438 Eq. 4: W_est(t) = W_max * beta + [3 * (1 - beta) / (1 + beta)] * (t / RTT)
    pub fn wEst(t_sec: f64, rtt_sec: f64, w_max_segs: f64) f64 {
        if (rtt_sec <= 1e-6) return w_max_segs * BETA_CUBIC;
        const alpha = (3.0 * (1.0 - BETA_CUBIC)) / (1.0 + BETA_CUBIC);
        return w_max_segs * BETA_CUBIC + alpha * (t_sec / rtt_sec);
    }

    pub fn onAck(self: *CubicController, acked_segs: f64, rtt_us: u64, now_us: u64) void {
        const dmin_us = self.rtt_min.update(rtt_us, now_us);
        self.acked_seq += @intFromFloat(@max(1.0, acked_segs));
        self.next_send_seq = self.acked_seq + @as(u64, @intFromFloat(@max(1.0, self.cwnd_segs)));
        self.total_acked_segs += @intFromFloat(@max(1.0, acked_segs));

        if (self.cwnd_segs < self.ssthresh_segs and self.hs.phase != .congestion_avoidance) {
            self.hs.onRttSample(rtt_us, self.acked_seq, self.next_send_seq);

            switch (self.hs.phase) {
                .slow_start => {
                    // RFC 9406 Limited Slow Start cap
                    const growth = @min(acked_segs, 8.0);
                    self.cwnd_segs += growth;
                    return;
                },
                .css => {
                    // Conservative Slow Start: grow by acked_segs / CSS_GROWTH_DIVISOR
                    self.cwnd_segs += acked_segs / hystart.HyStartState.CSS_GROWTH_DIVISOR;
                    return;
                },
                .congestion_avoidance => {
                    // Exited HyStart++ into CA: set ssthresh and start CUBIC epoch
                    self.ssthresh_segs = self.cwnd_segs;
                    self.w_max = self.cwnd_segs;
                    self.w_last_max = self.cwnd_segs;
                    self.has_epoch = false;
                },
            }
        }

        // Congestion Avoidance (RFC 9438 Section 4.2)
        if (!self.has_epoch) {
            self.epoch_start_us = now_us;
            self.has_epoch = true;
            if (self.cwnd_segs < self.w_max) {
                self.k_sec = computeK(self.w_max - self.cwnd_segs);
                // Actually in RFC 9438: K = cbrt((W_max - cwnd_epoch_start) / C)
                // when resuming without fresh loss, or computeK(w_max) after loss
                if (self.loss_events > 0) {
                    self.k_sec = computeK(self.w_max);
                }
                self.origin_point = self.w_max;
            } else {
                self.k_sec = 0.0;
                self.origin_point = self.cwnd_segs;
                self.w_max = self.cwnd_segs;
            }
            self.w_est = self.cwnd_segs;
        }

        const rtt_sec: f64 = @as(f64, @floatFromInt(dmin_us)) / 1_000_000.0;
        const t_sec: f64 = @as(f64, @floatFromInt(now_us - self.epoch_start_us)) / 1_000_000.0;

        const target_cubic = wCubic(t_sec + rtt_sec, self.k_sec, self.origin_point);
        const target_est = wEst(t_sec, rtt_sec, self.origin_point);

        if (t_sec < self.k_sec) {
            self.cubic_concave_ticks += 1;
        } else {
            self.cubic_convex_ticks += 1;
        }

        var target = target_cubic;
        if (target_est > target_cubic) {
            target = target_est;
            self.reno_friendly_ticks += 1;
        }

        if (target > self.cwnd_segs) {
            const inc = ((target - self.cwnd_segs) / self.cwnd_segs) * acked_segs;
            self.cwnd_segs += inc;
        } else {
            self.cwnd_segs += (0.01 / self.cwnd_segs) * acked_segs;
        }
    }

    pub fn onLoss(self: *CubicController, now_us: u64, is_rto: bool) void {
        self.loss_events += 1;
        self.hs.exitToCa();
        self.has_epoch = false;
        self.epoch_start_us = now_us;

        // RFC 9438 Section 4.6 Fast Convergence
        if (self.cwnd_segs < self.w_last_max) {
            self.w_last_max = self.cwnd_segs;
            self.w_max = self.cwnd_segs * ((1.0 + BETA_CUBIC) * 0.5);
            self.fast_conv_events += 1;
        } else {
            self.w_last_max = self.cwnd_segs;
            self.w_max = self.cwnd_segs;
        }

        self.ssthresh_segs = @max(self.cwnd_segs * BETA_CUBIC, 2.0);
        if (is_rto) {
            self.rto_events += 1;
            self.cwnd_segs = 1.0;
            self.k_sec = computeK(self.w_max);
        } else {
            self.cwnd_segs = self.ssthresh_segs;
            self.k_sec = computeK(self.w_max);
        }
    }
};
