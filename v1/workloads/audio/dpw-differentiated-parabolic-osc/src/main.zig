const std = @import("std");
const dpw = @import("dpw_osc.zig");

const SAMPLE_RATE: f64 = 48000.0;
const BLOCK_LEN: usize = 1024;

var out_buf: [BLOCK_LEN]f64 = undefined;

fn midiToHz(midi: f64) f64 {
    return 440.0 * std.math.pow(f64, 2.0, (midi - 69.0) / 12.0);
}

fn mix64(h_in: u64, x: u64) u64 {
    var h = h_in ^ x;
    h *%= 0x100000001b3;
    h ^= h >> 33;
    h *%= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}

fn quantize(v_in: f64) u64 {
    const v = std.math.clamp(v_in, -2.0, 2.0);
    const q: i64 = @intFromFloat(@round(v * 4194303.0));
    return @bitCast(q);
}

/// Measure DFT bin power at an arbitrary frequency using exact Goertzel/quadrature projection.
fn measureTonePower(samples: []const f64, freq_hz: f64, fs: f64) f64 {
    const w = 2.0 * std.math.pi * freq_hz / fs;
    var re: f64 = 0.0;
    var im: f64 = 0.0;
    for (samples, 0..) |s, i| {
        const ang = w * @as(f64, @floatFromInt(i));
        re += s * std.math.cos(ang);
        im += s * std.math.sin(ang);
    }
    const n = @as(f64, @floatFromInt(samples.len));
    return (re * re + im * im) / (n * n);
}

/// Verify DPW3 strongly suppresses aliased harmonic foldback at f0 = 7000 Hz (48 kHz fs).
/// For 7000 Hz, 4th harmonic = 28000 Hz -> folds to 20000 Hz; 7th harmonic = 49000 Hz -> folds to 1000 Hz!
fn verifyAliasingSuppression() bool {
    const f0 = 7000.0;
    var naive = dpw.DpwOsc.init(SAMPLE_RATE, f0, -1.0);
    var dpw3 = dpw.DpwOsc.init(SAMPLE_RATE, f0, -1.0);

    var naive_buf: [BLOCK_LEN]f64 = undefined;
    var dpw3_buf: [BLOCK_LEN]f64 = undefined;

    for (0..BLOCK_LEN) |i| {
        naive_buf[i] = naive.nextNaive();
        dpw3_buf[i] = dpw3.nextDpw3();
    }

    const skip = 16;
    const naive_alias = measureTonePower(naive_buf[skip..], 1000.0, SAMPLE_RATE);
    const dpw3_alias = measureTonePower(dpw3_buf[skip..], 1000.0, SAMPLE_RATE);
    const dpw3_fund = measureTonePower(dpw3_buf[skip..], f0, SAMPLE_RATE);

    if (dpw3_fund < 0.05) return false;
    // DPW3 must suppress the 7th harmonic alias at 1000 Hz much stronger than naive sawtooth
    if (dpw3_alias >= naive_alias * 0.05) return false;
    return true;
}

export fn benchmark() u64 {
    if (!verifyAliasingSuppression()) {
        return 0xDEAD_0002_0000_0001;
    }

    var checksum: u64 = 0xcbf29ce484222325;

    // Sweep 12 MIDI pitches from bass (C2=36) up to high lead (C7=96) across DPW2, DPW3, and PWM.
    var osc2 = dpw.DpwOsc.init(SAMPLE_RATE, midiToHz(36.0), -0.75);
    var osc3 = dpw.DpwOsc.init(SAMPLE_RATE, midiToHz(36.0), -0.25);

    var step: usize = 0;
    while (step < 12) : (step += 1) {
        const midi = 36.0 + @as(f64, @floatFromInt(step)) * 5.0;
        const f0 = midiToHz(midi);
        osc2.setFrequency(f0);
        osc3.setFrequency(f0);

        const duty = 0.20 + 0.05 * @as(f64, @floatFromInt(step));
        var pwm = dpw.DpwPwmOsc.init(SAMPLE_RATE, f0, duty);

        var energy: f64 = 0.0;
        for (0..BLOCK_LEN) |i| {
            // Pitch-bent dual-oscillator mix + PWM sub-layer
            if ((i & 63) == 0 and i > 0) {
                const vibrato = 1.0 + 0.004 * std.math.sin(@as(f64, @floatFromInt(i)) * 0.02);
                osc2.setFrequency(f0 * vibrato);
                osc3.setFrequency(f0 * (2.0 - vibrato));
            }
            const s2 = osc2.nextDpw2();
            const s3 = osc3.nextDpw3();
            const sp = pwm.nextSample();
            const mixed = 0.35 * s2 + 0.45 * s3 + 0.20 * sp;
            out_buf[i] = mixed;
            energy += mixed * mixed;

            if ((i & 7) == 0) {
                checksum = mix64(checksum, quantize(mixed));
            }
        }

        const p_fund = measureTonePower(&out_buf, f0, SAMPLE_RATE);
        checksum = mix64(checksum, quantize(energy / @as(f64, @floatFromInt(BLOCK_LEN))));
        checksum = mix64(checksum, quantize(p_fund));
    }

    return checksum;
}
