const std = @import("std");

pub const RttSample = struct {
    rtt_us: u64 = 0,
    time_us: u64 = 0,
};

/// Windowed min-RTT filter tracking minimum observed RTT over a sliding window (default 10s).
pub const RttMinFilter = struct {
    window_us: u64 = 10_000_000,
    samples: [3]RttSample = .{ .{}, .{}, .{} },
    has_sample: bool = false,
    srtt_us: f64 = 0.0,
    rttvar_us: f64 = 0.0,

    pub fn init(window_us: u64) RttMinFilter {
        return .{ .window_us = window_us };
    }

    pub fn update(self: *RttMinFilter, rtt_us: u64, now_us: u64) u64 {
        const clamped_rtt = if (rtt_us < 100) 100 else rtt_us;

        // RFC 6298 SRTT / RTTVAR update
        const rtt_f: f64 = @floatFromInt(clamped_rtt);
        if (!self.has_sample) {
            self.has_sample = true;
            self.srtt_us = rtt_f;
            self.rttvar_us = rtt_f * 0.5;
            self.samples[0] = .{ .rtt_us = clamped_rtt, .time_us = now_us };
            self.samples[1] = self.samples[0];
            self.samples[2] = self.samples[0];
            return clamped_rtt;
        }

        const err = @abs(self.srtt_us - rtt_f);
        self.rttvar_us = 0.75 * self.rttvar_us + 0.25 * err;
        self.srtt_us = 0.875 * self.srtt_us + 0.125 * rtt_f;

        const expire_before = if (now_us > self.window_us) now_us - self.window_us else 0;
        if (clamped_rtt <= self.samples[0].rtt_us or self.samples[0].time_us < expire_before) {
            const s = RttSample{ .rtt_us = clamped_rtt, .time_us = now_us };
            self.samples[0] = s;
            self.samples[1] = s;
            self.samples[2] = s;
            return clamped_rtt;
        }

        const quarter = self.window_us / 4;
        if (now_us >= self.samples[1].time_us + quarter and clamped_rtt <= self.samples[1].rtt_us) {
            self.samples[1] = .{ .rtt_us = clamped_rtt, .time_us = now_us };
            self.samples[2] = self.samples[1];
        } else if (now_us >= self.samples[2].time_us + (self.window_us / 2) and clamped_rtt <= self.samples[2].rtt_us) {
            self.samples[2] = .{ .rtt_us = clamped_rtt, .time_us = now_us };
        }

        if (self.samples[0].time_us < expire_before) {
            self.samples[0] = self.samples[1];
            self.samples[1] = self.samples[2];
            self.samples[2] = .{ .rtt_us = clamped_rtt, .time_us = now_us };
        }

        return self.samples[0].rtt_us;
    }

    pub fn minRttUs(self: *const RttMinFilter) u64 {
        return if (self.has_sample) self.samples[0].rtt_us else 50_000;
    }
};
