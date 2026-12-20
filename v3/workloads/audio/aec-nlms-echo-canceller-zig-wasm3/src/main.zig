const std = @import("std");
const synth = @import("synth.zig");
const room_sim = @import("room_sim.zig");
const nlms = @import("nlms.zig");

const TOTAL_SAMPLES: usize = 4096;
const FRAME_LEN: usize = 128;

var far_end: [TOTAL_SAMPLES]f32 align(16) = undefined;
var near_end: [TOTAL_SAMPLES]f32 align(16) = undefined;
var cleaned_out: [TOTAL_SAMPLES]f32 align(16) = undefined;
var room_path: room_sim.RoomEchoPath = undefined;
var canceller: nlms.NlmsCanceller = undefined;

inline fn fnv1a64(h: u64, val: u64) u64 {
    var x = h ^ val;
    x *%= 1099511628211;
    return x;
}

/// Quantize 4 float samples to saturating signed 16-bit PCM using Wasm2
/// saturating float-to-int (`i32.trunc_sat_f32_s`) and pack into a hash.
inline fn hashPcmQuad(h: u64, v: @Vector(4, f32)) u64 {
    const scaled = v * @as(@Vector(4, f32), @splat(32767.0));
    const clamped = @min(@max(scaled, @as(@Vector(4, f32), @splat(-32768.0))), @as(@Vector(4, f32), @splat(32767.0)));
    const ints: @Vector(4, i32) = @intFromFloat(clamped);
    var acc = h;
    inline for (0..4) |lane| {
        const s16: i16 = @truncate(ints[lane]);
        acc = fnv1a64(acc, @as(u16, @bitCast(s16)));
    }
    return acc;
}

export fn benchmark() u64 {
    // 1. Synthesize deterministic far-end VoIP speech and near-end double-talk
    var far_gen = synth.SpeechSynthesizer.init(0xA11CE5EED1234567);
    var near_gen = synth.SpeechSynthesizer.init(0xB0B5EED89ABCDEF1);
    far_gen.generateFarEnd(&far_end);
    near_gen.generateNearEnd(&near_end);

    // 2. Reset acoustic room simulator & 2048-tap NLMS canceller
    room_path = room_sim.RoomEchoPath.init(0xD00D5EED55AA3311);
    canceller = nlms.NlmsCanceller.init();

    var hash: u64 = 14695981039346656037;
    var erle_accum: f32 = 0.0;

    // 3. Process 32 frames of 128 samples (4096 total)
    var frame_idx: usize = 0;
    while (frame_idx < TOTAL_SAMPLES) : (frame_idx += FRAME_LEN) {
        var frame_erle: f32 = 0.0;
        for (0..FRAME_LEN) |j| {
            const idx = frame_idx + j;
            const far_s = far_end[idx];
            const echo_s = room_path.step(far_s);
            const mic_s = echo_s + near_end[idx];

            const res = canceller.processSample(far_s, mic_s);
            cleaned_out[idx] = res.cleaned;
            frame_erle = res.erle_db;
        }
        erle_accum += frame_erle;

        // Hash frame cleaned PCM16 via SIMD vector load + saturating float-to-int
        var j: usize = 0;
        while (j < FRAME_LEN) : (j += 4) {
            const q: @Vector(4, f32) = cleaned_out[frame_idx + j ..][0..4].*;
            hash = hashPcmQuad(hash, q);
        }

        // Quantize ERLE in tenths of a dB
        const erle_q: i32 = std.math.lossyCast(i32, frame_erle * 10.0);
        hash = fnv1a64(hash, @as(u32, @bitCast(erle_q)));
    }

    // Also include final converged weight vector norm in checksum
    var w_norm: @Vector(4, f32) = @splat(0.0);
    var k: usize = 0;
    while (k < nlms.N_TAPS) : (k += 4) {
        const w: @Vector(4, f32) = canceller.weights[k..][0..4].*;
        w_norm += w * w;
    }
    const w_norm_q: i32 = std.math.lossyCast(i32, @reduce(.Add, w_norm) * 10000.0);
    hash = fnv1a64(hash, @as(u32, @bitCast(w_norm_q)));
    const avg_erle_q: i32 = std.math.lossyCast(i32, (erle_accum / 32.0) * 100.0);
    hash = fnv1a64(hash, @as(u32, @bitCast(avg_erle_q)));

    return hash;
}
