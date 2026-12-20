const std = @import("std");
const adpcm = @import("adpcm.zig");
const tables = @import("tables.zig");

const MONO_SAMPLES = 2049;
const STEREO_FRAMES = 1025;

var pcm_mono_in: [MONO_SAMPLES]i16 = undefined;
var pcm_mono_out: [MONO_SAMPLES]i16 = undefined;
var adpcm_buf: [2048]u8 = undefined;

var pcm_stereo_in: [STEREO_FRAMES * 2]i16 = undefined;
var pcm_stereo_out: [STEREO_FRAMES * 2]i16 = undefined;

fn synthSweepChord(buf: []i16) void {
    var phase1: u32 = 0;
    var phase2: u32 = 0;
    for (buf, 0..) |*s, i| {
        const freq1: u32 = 3 + @as(u32, @intCast(i / 128));
        const freq2: u32 = 11;
        const v1 = tables.fastSinQ15(phase1 >> 4);
        const v2 = tables.fastSinQ15(phase2 >> 4);
        const mixed = @divTrunc(v1 * 3 + v2, 5);
        s.* = @intCast(adpcm.clampSample(mixed));
        phase1 +%= freq1 * 2;
        phase2 +%= freq2 * 2;
    }
}

fn synthExtremeTransients(buf: []i16) void {
    var rng: u32 = 0x51A7F00D;
    for (buf, 0..) |*s, i| {
        if (i < 256) {
            // Full-scale square oscillation to test positive/negative clamp boundaries
            s.* = if ((i & 8) == 0) 32767 else -32768;
        } else if (i < 640) {
            // Decaying sawtooth
            const amp: i32 = @intCast(32767 - @as(i32, @intCast(i - 256)) * 80);
            const saw: i32 = @as(i32, @intCast((i & 31))) * 2048 - 32768;
            s.* = @intCast(adpcm.clampSample(@divTrunc(saw * amp, 32768)));
        } else if (i < 1024) {
            // Near-silence dither to drive step index down to 0
            s.* = @as(i16, @intCast(@as(i32, @intCast(i & 3)) - 2));
        } else {
            // High-amplitude pseudo-random speech-like impulses
            rng = rng *% 1664525 +% 1013904223;
            const raw: i32 = @as(i32, @bitCast(rng)) >> 17;
            s.* = @intCast(adpcm.clampSample(raw));
        }
    }
}

fn synthStereoSignal(buf: []i16, frames: usize) void {
    var p_l: u32 = 0;
    var p_r: u32 = 64 << 4; // 90 deg phase offset
    var f: usize = 0;
    while (f < frames) : (f += 1) {
        const env: i32 = if (f < 512) @intCast(12000 + f * 35) else @intCast(30000 - (f - 512) * 40);
        const l_val = @divTrunc(tables.fastSinQ15(p_l >> 4) * env, 32768);
        const r_val = @divTrunc(tables.fastSinQ15(p_r >> 4) * env, 32768);
        buf[f * 2] = @intCast(adpcm.clampSample(l_val));
        buf[f * 2 + 1] = @intCast(adpcm.clampSample(r_val));
        p_l +%= 19;
        p_r +%= 29;
    }
}

fn hashI16Slice(h: *std.hash.Fnv1a_64, data: []const i16) void {
    for (data) |s| {
        const u: u16 = @bitCast(s);
        const bytes = [2]u8{ @intCast(u & 0xFF), @intCast((u >> 8) & 0xFF) };
        h.update(&bytes);
    }
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var total_abs_err: u64 = 0;
    var max_abs_err: i32 = 0;

    // Profile 0 & 1: Mono IMA-ADPCM blocks
    var profile: u32 = 0;
    while (profile < 2) : (profile += 1) {
        if (profile == 0) {
            synthSweepChord(&pcm_mono_in);
        } else {
            synthExtremeTransients(&pcm_mono_in);
        }
        @memset(&pcm_mono_out, 0);
        @memset(&adpcm_buf, 0);

        var enc_state: adpcm.AdpcmState = undefined;
        var dec_state: adpcm.AdpcmState = undefined;
        const init_idx: i32 = if (profile == 0) 0 else 44;
        const comp_len = adpcm.encodeMonoBlock(&pcm_mono_in, init_idx, &adpcm_buf, &enc_state);

        if (!adpcm.decodeMonoBlock(adpcm_buf[0..comp_len], MONO_SAMPLES, &pcm_mono_out, &dec_state)) {
            return 0xDEAD000100000000 | @as(u64, profile);
        }
        // Encoder and decoder predictors & step indices must remain bit-exact synchronized
        if (enc_state.predictor != dec_state.predictor or enc_state.index != dec_state.index) {
            return 0xDEAD000200000000 | @as(u64, profile);
        }
        if (dec_state.index < 0 or dec_state.index > 88) {
            return 0xDEAD000300000000 | @as(u64, @bitCast(@as(i64, dec_state.index)));
        }
        if (pcm_mono_out[0] != pcm_mono_in[0]) {
            return 0xDEAD000400000000 | @as(u64, profile);
        }

        for (pcm_mono_in, pcm_mono_out) |orig, rec| {
            const diff = @as(i32, orig) - @as(i32, rec);
            const abs_diff = if (diff < 0) -diff else diff;
            total_abs_err += @intCast(abs_diff);
            if (abs_diff > max_abs_err) max_abs_err = abs_diff;
        }

        hasher.update(adpcm_buf[0..comp_len]);
        hashI16Slice(&hasher, &pcm_mono_out);
        const st_bytes = [4]u8{
            @intCast(@as(u32, @bitCast(dec_state.predictor)) & 0xFF),
            @intCast((@as(u32, @bitCast(dec_state.predictor)) >> 8) & 0xFF),
            @intCast(dec_state.index & 0xFF),
            @intCast(comp_len & 0xFF),
        };
        hasher.update(&st_bytes);
    }

    // Profile 2: Stereo interleaved IMA-ADPCM block
    synthStereoSignal(&pcm_stereo_in, STEREO_FRAMES);
    @memset(&pcm_stereo_out, 0);
    @memset(&adpcm_buf, 0);

    var enc_l: adpcm.AdpcmState = undefined;
    var enc_r: adpcm.AdpcmState = undefined;
    var dec_l: adpcm.AdpcmState = undefined;
    var dec_r: adpcm.AdpcmState = undefined;

    const stereo_bytes = adpcm.encodeStereoBlock(&pcm_stereo_in, STEREO_FRAMES, &adpcm_buf, &enc_l, &enc_r);
    if (!adpcm.decodeStereoBlock(adpcm_buf[0..stereo_bytes], STEREO_FRAMES, &pcm_stereo_out, &dec_l, &dec_r)) {
        return 0xDEAD000500000000;
    }
    if (enc_l.predictor != dec_l.predictor or enc_l.index != dec_l.index or
        enc_r.predictor != dec_r.predictor or enc_r.index != dec_r.index)
    {
        return 0xDEAD000600000000;
    }

    for (pcm_stereo_in, pcm_stereo_out) |orig, rec| {
        const diff = @as(i32, orig) - @as(i32, rec);
        const abs_diff = if (diff < 0) -diff else diff;
        total_abs_err += @intCast(abs_diff);
        if (abs_diff > max_abs_err) max_abs_err = abs_diff;
    }

    hasher.update(adpcm_buf[0..stereo_bytes]);
    hashI16Slice(&hasher, &pcm_stereo_out);

    const crc = std.hash.Crc32.hash(adpcm_buf[0..stereo_bytes]);
    const summary = (@as(u64, crc) << 32) ^ total_abs_err ^ @as(u64, @intCast(max_abs_err));
    return hasher.final() ^ summary;
}
