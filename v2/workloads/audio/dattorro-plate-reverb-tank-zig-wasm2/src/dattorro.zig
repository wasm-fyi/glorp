const std = @import("std");
const dly = @import("delay.zig");

pub const DattorroConfig = struct {
    sample_rate: f32,
    pre_delay_ms: f32,
    bandwidth: f32,       // input lowpass [0..1]
    input_diff1: f32,     // ~0.750
    input_diff2: f32,     // ~0.625
    decay: f32,           // [0.1..0.95]
    decay_diff1: f32,     // ~0.70
    decay_diff2: f32,     // ~0.50
    damping: f32,         // tank high-freq damping [0.05..0.95]
    mod_rate_hz: f32,     // ~0.8 - 1.5 Hz
    mod_excursion_ms: f32,
    wet_mix: f32,
};

fn scaleSamples(nominal_29761: f32, fs: f32) usize {
    const s = nominal_29761 * (fs / 29761.0);
    return @max(@as(usize, @intFromFloat(@round(s))), 2);
}

fn scaleSamplesF(nominal_29761: f32, fs: f32) f32 {
    return @max(nominal_29761 * (fs / 29761.0), 4.0);
}

pub const DattorroPlate = struct {
    cfg: DattorroConfig,
    pre_delay: dly.DelayLine,
    pre_delay_samples: usize,
    input_bw: dly.OnePoleFilter,
    in_diff: [4]dly.AllPassDiffuser,

    // Figure-8 cross-coupled tank (Left & Right halves)
    tank_mod_ap1: [2]dly.ModAllPassDiffuser,
    tank_delay1: [2]dly.DelayLine,
    tank_delay1_len: [2]usize,
    tank_damp: [2]dly.OnePoleFilter,
    tank_ap2: [2]dly.AllPassDiffuser,
    tank_delay2: [2]dly.DelayLine,
    tank_delay2_len: [2]usize,
    cross_state: [2]f32,

    // Quadrature LFO phase state
    lfo_phase: f64,
    lfo_inc: f64,

    // Canonical Dattorro 7-tap stereo output positions (scaled to fs)
    taps_l: [7]usize,
    taps_r: [7]usize,

    pub fn init(alloc: std.mem.Allocator, cfg: DattorroConfig) !DattorroPlate {
        const fs = cfg.sample_rate;
        const pre_samples = @max(@as(usize, @intFromFloat(cfg.pre_delay_ms * 0.001 * fs)), 1);
        const exc_samples = cfg.mod_excursion_ms * 0.001 * fs;

        var pre_delay = try dly.DelayLine.init(alloc, pre_samples + 4);
        errdefer _ = &pre_delay;

        const in_diff = [4]dly.AllPassDiffuser{
            try dly.AllPassDiffuser.init(alloc, scaleSamples(142.0, fs), cfg.input_diff1),
            try dly.AllPassDiffuser.init(alloc, scaleSamples(107.0, fs), cfg.input_diff1),
            try dly.AllPassDiffuser.init(alloc, scaleSamples(379.0, fs), cfg.input_diff2),
            try dly.AllPassDiffuser.init(alloc, scaleSamples(277.0, fs), cfg.input_diff2),
        };

        // Note: Dattorro sign convention puts negative decay_diff1 on input of mod AP1
        const tank_mod_ap1 = [2]dly.ModAllPassDiffuser{
            try dly.ModAllPassDiffuser.init(alloc, scaleSamplesF(672.0, fs), exc_samples, -cfg.decay_diff1),
            try dly.ModAllPassDiffuser.init(alloc, scaleSamplesF(908.0, fs), exc_samples, -cfg.decay_diff1),
        };

        const d1_l = scaleSamples(4453.0, fs);
        const d1_r = scaleSamples(4217.0, fs);
        const tank_delay1 = [2]dly.DelayLine{
            try dly.DelayLine.init(alloc, d1_l + 4),
            try dly.DelayLine.init(alloc, d1_r + 4),
        };

        const tank_ap2 = [2]dly.AllPassDiffuser{
            try dly.AllPassDiffuser.init(alloc, scaleSamples(1800.0, fs), cfg.decay_diff2),
            try dly.AllPassDiffuser.init(alloc, scaleSamples(2656.0, fs), cfg.decay_diff2),
        };

        const d2_l = scaleSamples(3720.0, fs);
        const d2_r = scaleSamples(3163.0, fs);
        const tank_delay2 = [2]dly.DelayLine{
            try dly.DelayLine.init(alloc, d2_l + 4),
            try dly.DelayLine.init(alloc, d2_r + 4),
        };

        return .{
            .cfg = cfg,
            .pre_delay = pre_delay,
            .pre_delay_samples = pre_samples,
            .input_bw = dly.OnePoleFilter.init(cfg.bandwidth),
            .in_diff = in_diff,
            .tank_mod_ap1 = tank_mod_ap1,
            .tank_delay1 = tank_delay1,
            .tank_delay1_len = .{ d1_l, d1_r },
            .tank_damp = .{
                dly.OnePoleFilter.init(1.0 - cfg.damping),
                dly.OnePoleFilter.init(1.0 - cfg.damping),
            },
            .tank_ap2 = tank_ap2,
            .tank_delay2 = tank_delay2,
            .tank_delay2_len = .{ d2_l, d2_r },
            .cross_state = .{ 0.0, 0.0 },
            .lfo_phase = 0.0,
            .lfo_inc = (2.0 * std.math.pi * @as(f64, cfg.mod_rate_hz)) / @as(f64, fs),
            .taps_l = .{
                scaleSamples(266.0, fs),
                scaleSamples(2974.0, fs),
                scaleSamples(1913.0, fs),
                scaleSamples(1996.0, fs),
                scaleSamples(1990.0, fs),
                scaleSamples(187.0, fs),
                scaleSamples(1066.0, fs),
            },
            .taps_r = .{
                scaleSamples(353.0, fs),
                scaleSamples(3627.0, fs),
                scaleSamples(1228.0, fs),
                scaleSamples(2673.0, fs),
                scaleSamples(2111.0, fs),
                scaleSamples(335.0, fs),
                scaleSamples(121.0, fs),
            },
        };
    }

    pub fn processSample(self: *DattorroPlate, in_l: f32, in_r: f32) struct { l: f32, r: f32 } {
        const mono = 0.5 * (in_l + in_r);

        // 1. Pre-delay + input bandwidth lowpass + 4 cascaded input all-pass diffusers
        self.pre_delay.write(mono);
        var x = self.pre_delay.readTap(self.pre_delay_samples);
        x = self.input_bw.process(x);
        inline for (0..4) |i| {
            x = self.in_diff[i].process(x);
        }

        // 2. Quadrature LFO values for left and right tank modulation
        const lfo_l: f32 = @floatCast(@sin(self.lfo_phase));
        const lfo_r: f32 = @floatCast(@cos(self.lfo_phase));
        self.lfo_phase += self.lfo_inc;
        if (self.lfo_phase >= 2.0 * std.math.pi) {
            self.lfo_phase -= 2.0 * std.math.pi;
        }

        // 3. Cross-coupled figure-eight tank
        const prev_right_out = self.cross_state[1];
        const prev_left_out = self.cross_state[0];

        const in_tank_l = x + prev_right_out;
        const in_tank_r = x + prev_left_out;

        // Left branch
        var acc_l = self.tank_mod_ap1[0].process(in_tank_l, lfo_l);
        self.tank_delay1[0].write(acc_l);
        acc_l = self.tank_delay1[0].readTap(self.tank_delay1_len[0]);
        acc_l = self.tank_damp[0].process(acc_l) * self.cfg.decay;
        acc_l = self.tank_ap2[0].process(acc_l);
        self.tank_delay2[0].write(acc_l);
        const out_tank_l = self.tank_delay2[0].readTap(self.tank_delay2_len[0]) * self.cfg.decay;

        // Right branch
        var acc_r = self.tank_mod_ap1[1].process(in_tank_r, lfo_r);
        self.tank_delay1[1].write(acc_r);
        acc_r = self.tank_delay1[1].readTap(self.tank_delay1_len[1]);
        acc_r = self.tank_damp[1].process(acc_r) * self.cfg.decay;
        acc_r = self.tank_ap2[1].process(acc_r);
        self.tank_delay2[1].write(acc_r);
        const out_tank_r = self.tank_delay2[1].readTap(self.tank_delay2_len[1]) * self.cfg.decay;

        self.cross_state[0] = out_tank_l;
        self.cross_state[1] = out_tank_r;

        // 4. Multi-tap decorrelated stereo summation (exact Dattorro tap signs)
        var wet_l: f32 = 0.0;
        wet_l += 0.6 * self.tank_delay1[1].readTap(self.taps_l[0]);
        wet_l += 0.6 * self.tank_delay1[1].readTap(self.taps_l[1]);
        wet_l -= 0.6 * self.tank_ap2[1].delay.readTap(self.taps_l[2]);
        wet_l += 0.6 * self.tank_delay2[1].readTap(self.taps_l[3]);
        wet_l -= 0.6 * self.tank_delay1[0].readTap(self.taps_l[4]);
        wet_l -= 0.6 * self.tank_ap2[0].delay.readTap(self.taps_l[5]);
        wet_l -= 0.6 * self.tank_delay2[0].readTap(self.taps_l[6]);

        var wet_r: f32 = 0.0;
        wet_r += 0.6 * self.tank_delay1[0].readTap(self.taps_r[0]);
        wet_r += 0.6 * self.tank_delay1[0].readTap(self.taps_r[1]);
        wet_r -= 0.6 * self.tank_ap2[0].delay.readTap(self.taps_r[2]);
        wet_r += 0.6 * self.tank_delay2[0].readTap(self.taps_r[3]);
        wet_r -= 0.6 * self.tank_delay1[1].readTap(self.taps_r[4]);
        wet_r -= 0.6 * self.tank_ap2[1].delay.readTap(self.taps_r[5]);
        wet_r -= 0.6 * self.tank_delay2[1].readTap(self.taps_r[6]);

        const dry = 1.0 - self.cfg.wet_mix;
        return .{
            .l = dry * in_l + self.cfg.wet_mix * wet_l,
            .r = dry * in_r + self.cfg.wet_mix * wet_r,
        };
    }

    pub fn processBlock(
        self: *DattorroPlate,
        in_l: []const f32,
        in_r: []const f32,
        out_l: []f32,
        out_r: []f32,
    ) void {
        for (0..in_l.len) |i| {
            const res = self.processSample(in_l[i], in_r[i]);
            out_l[i] = res.l;
            out_r[i] = res.r;
        }
    }
};
