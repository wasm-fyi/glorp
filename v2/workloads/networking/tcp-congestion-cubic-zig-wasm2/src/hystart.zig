/// RFC 9406 HyStart++ (Hybrid Slow Start with Conservative Slow Start).
pub const Phase = enum(u8) {
    slow_start,
    css, // Conservative Slow Start
    congestion_avoidance,
};

pub const HyStartState = struct {
    pub const N_RTT_SAMPLE: u32 = 8;
    pub const MIN_RTT_THRESH_US: u64 = 4_000;
    pub const MAX_RTT_THRESH_US: u64 = 16_000;
    pub const MIN_RTT_DIVISOR: u64 = 8;
    pub const CSS_GROWTH_DIVISOR: f64 = 4.0;
    pub const CSS_ROUNDS: u32 = 5;

    phase: Phase = .slow_start,
    last_round_min_rtt: u64 = std.math.maxInt(u64),
    curr_round_min_rtt: u64 = std.math.maxInt(u64),
    css_baseline_min_rtt: u64 = std.math.maxInt(u64),
    rtt_sample_count: u32 = 0,
    round_end_seq: u64 = 0,
    css_rounds_elapsed: u32 = 0,
    css_entries: u32 = 0,
    css_reversions: u32 = 0,

    const std = @import("std");

    pub fn init(initial_seq: u64) HyStartState {
        return .{ .round_end_seq = initial_seq };
    }

    pub fn beginRound(self: *HyStartState, next_send_seq: u64) void {
        if (self.phase == .css) {
            // RFC 9406 Section 4.3: revert to standard Slow Start if delay spike subsided
            if (self.rtt_sample_count >= N_RTT_SAMPLE and self.curr_round_min_rtt < self.css_baseline_min_rtt) {
                self.css_baseline_min_rtt = std.math.maxInt(u64);
                self.css_rounds_elapsed = 0;
                self.phase = .slow_start;
                self.css_reversions += 1;
            } else {
                self.css_rounds_elapsed += 1;
                if (self.css_rounds_elapsed >= CSS_ROUNDS) {
                    self.phase = .congestion_avoidance;
                }
            }
        }

        if (self.rtt_sample_count >= N_RTT_SAMPLE) {
            self.last_round_min_rtt = self.curr_round_min_rtt;
        }
        self.curr_round_min_rtt = std.math.maxInt(u64);
        self.rtt_sample_count = 0;
        self.round_end_seq = next_send_seq;
    }

    pub fn onRttSample(self: *HyStartState, rtt_us: u64, acked_seq: u64, next_send_seq: u64) void {
        if (self.phase == .congestion_avoidance) return;

        if (acked_seq >= self.round_end_seq) {
            self.beginRound(next_send_seq);
        }

        if (rtt_us < self.curr_round_min_rtt) {
            self.curr_round_min_rtt = rtt_us;
        }
        self.rtt_sample_count += 1;

        if (self.phase == .slow_start and
            self.rtt_sample_count >= N_RTT_SAMPLE and
            self.last_round_min_rtt != std.math.maxInt(u64))
        {
            var rtt_thresh = self.last_round_min_rtt / MIN_RTT_DIVISOR;
            if (rtt_thresh < MIN_RTT_THRESH_US) rtt_thresh = MIN_RTT_THRESH_US;
            if (rtt_thresh > MAX_RTT_THRESH_US) rtt_thresh = MAX_RTT_THRESH_US;

            if (self.curr_round_min_rtt >= self.last_round_min_rtt + rtt_thresh) {
                self.css_baseline_min_rtt = self.curr_round_min_rtt;
                self.css_rounds_elapsed = 0;
                self.phase = .css;
                self.css_entries += 1;
            }
        }
    }

    pub fn exitToCa(self: *HyStartState) void {
        self.phase = .congestion_avoidance;
    }
};
