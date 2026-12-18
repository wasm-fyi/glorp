const biquad = @import("biquad.zig");
const fft = @import("fft.zig");

const Vec4 = biquad.Vec4;

const TOTAL_SAMPLES: usize = 1024;
const HOP: usize = fft.N / 2; // 128 samples (50% overlap)

var raw_audio: [TOTAL_SAMPLES]Vec4 = undefined;
var eq_audio: [TOTAL_SAMPLES]Vec4 = undefined;
var out_audio: [TOTAL_SAMPLES]Vec4 = undefined;
var fft_re: [fft.N]Vec4 = undefined;
var fft_im: [fft.N]Vec4 = undefined;

inline fn fnv1aUpdate(h: u32, v: u32) u32 {
    var x = h;
    x ^= v & 0xFF;
    x *%= 16777619;
    x ^= (v >> 8) & 0xFF;
    x *%= 16777619;
    x ^= (v >> 16) & 0xFF;
    x *%= 16777619;
    x ^= (v >> 24) & 0xFF;
    x *%= 16777619;
    return x;
}

/// Quantize a 4-channel float vector into clamped 16-bit fixed-point samples
/// (avoiding NaN/subnormal ambiguity across runtimes).
inline fn quantizeAndHash(h: u32, v: Vec4) u32 {
    const lo: Vec4 = @splat(-4.0);
    const hi: Vec4 = @splat(4.0);
    const scale: Vec4 = @splat(4096.0);
    const clamped = @min(@max(v, lo), hi) * scale;
    const qi: @Vector(4, i32) = @intFromFloat(clamped);
    var acc = h;
    inline for (0..4) |lane| {
        acc = fnv1aUpdate(acc, @bitCast(qi[lane]));
    }
    return acc;
}

/// Deterministic 4-channel harmonic + percussive transient audio synthesis.
fn synthesizeAudio(dst: *[TOTAL_SAMPLES]Vec4) void {
    var ph0: Vec4 = .{ 0.0, 0.13, 0.27, 0.41 };
    var ph1: Vec4 = .{ 0.05, 0.19, 0.33, 0.52 };
    const inc0: Vec4 = .{ 0.0115, 0.0147, 0.0089, 0.0193 };
    const inc1: Vec4 = .{ 0.0431, 0.0517, 0.0367, 0.0613 };
    const one: Vec4 = @splat(1.0);
    const two: Vec4 = @splat(2.0);
    const half: Vec4 = @splat(0.5);

    for (0..TOTAL_SAMPLES) |i| {
        ph0 += inc0;
        ph0 = @select(f32, ph0 >= one, ph0 - one, ph0);
        ph1 += inc1;
        ph1 = @select(f32, ph1 >= one, ph1 - one, ph1);

        // Smooth triangle + saw harmonic mixture (pure algebraic arithmetic)
        const tri0 = @abs(ph0 * @as(Vec4, @splat(4.0)) - two) - one;
        const saw1 = ph1 * two - one;
        const shaped0 = tri0 * (@as(Vec4, @splat(1.5)) - half * tri0 * tri0);

        // Periodic transient impulse every 128 samples
        const transient: Vec4 = if ((i & 127) < 4)
            .{ 0.45, -0.35, 0.40, -0.30 }
        else
            @splat(0.0);

        dst[i] = shaped0 * @as(Vec4, @splat(0.6)) + saw1 * @as(Vec4, @splat(0.28)) + transient;
    }
}

export fn benchmark() u32 {
    // 1. Synthesize deterministic 4-channel audio buffer
    synthesizeAudio(&raw_audio);

    // 2. Run 4-band cascaded SIMD128 parametric biquad EQ
    var eq = biquad.ParametricEq4.init();
    eq.processBlock(raw_audio[0..], eq_audio[0..]);

    // 3. Clear overlap-add output buffer
    for (0..TOTAL_SAMPLES) |i| {
        out_audio[i] = @splat(0.0);
    }

    var hash: u32 = 2166136261;

    // 4. Overlap-add STFT -> spectral analysis & dynamic gating -> ISTFT (50% overlap)
    var frame_start: usize = 0;
    while (frame_start + fft.N <= TOTAL_SAMPLES) : (frame_start += HOP) {
        for (0..fft.N) |k| {
            const win: Vec4 = @splat(fft.SQRT_HANN[k]);
            fft_re[k] = eq_audio[frame_start + k] * win;
            fft_im[k] = @splat(0.0);
        }

        fft.fft256(&fft_re, &fft_im, false);
        const frame_energy = fft.processSpectrum(&fft_re, &fft_im);
        hash = quantizeAndHash(hash, frame_energy * @as(Vec4, @splat(0.01)));
        fft.fft256(&fft_re, &fft_im, true);

        for (0..fft.N) |k| {
            const win: Vec4 = @splat(fft.SQRT_HANN[k]);
            out_audio[frame_start + k] += fft_re[k] * win;
        }
    }

    // 5. Quantized checksum over synthesized 4-channel overlap-add output
    for (0..TOTAL_SAMPLES) |i| {
        hash = quantizeAndHash(hash, out_audio[i]);
    }

    return hash;
}
