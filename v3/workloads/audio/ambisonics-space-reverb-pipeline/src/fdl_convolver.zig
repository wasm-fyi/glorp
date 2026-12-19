const std = @import("std");
const math = std.math;
const sh = @import("spherical_harmonics.zig");
const fft = @import("fft.zig");
const room = @import("room_acoustics.zig");

pub const NUM_SOURCES: usize = 4;
pub const NUM_BLOCKS: usize = 48; // 48 * 128 = 6144 samples per channel across 16 Ambisonic channels

pub const MovingSource = struct {
    base_freq: f32,
    orbit_radius: f32,
    orbit_speed: f32,
    elev_amp: f32,
    elev_speed: f32,
    phase0: f32,
    timbre: u8,
};

pub const RenderStats = struct {
    binaural_rms_l: f32,
    binaural_rms_r: f32,
    peak_level: f32,
    order_energy: [4]f32,
    limiter_triggers: u32,
    blocks_rendered: u32,
};

/// 2nd-order Linkwitz-Riley dual-band crossover state (16 Ambisonic channels) for basic vs max-rE decoding.
const Crossover16 = struct {
    lp1: [sh.NUM_CH]f32,
    lp2: [sh.NUM_CH]f32,
    alpha: f32,

    fn init(fc: f32) Crossover16 {
        const w = 2.0 * math.pi * fc / room.SAMPLE_RATE;
        return .{
            .lp1 = @splat(0.0),
            .lp2 = @splat(0.0),
            .alpha = w / (1.0 + w),
        };
    }

    fn split(self: *Crossover16, in_ch: *const [sh.NUM_CH]f32, lo_out: *[sh.NUM_CH]f32, hi_out: *[sh.NUM_CH]f32) void {
        const a = self.alpha;
        const oma = 1.0 - a;
        for (0..sh.NUM_CH) |c| {
            self.lp1[c] = a * in_ch[c] + oma * self.lp1[c];
            self.lp2[c] = a * self.lp1[c] + oma * self.lp2[c];
            lo_out[c] = self.lp2[c];
            hi_out[c] = in_ch[c] - self.lp2[c];
        }
    }
};

/// Synthesize one sample of deterministic musical source `src_idx` at sample time `n`.
fn synthSourceSample(src: MovingSource, n: usize) f32 {
    const t = @as(f32, @floatFromInt(n)) / room.SAMPLE_RATE;
    const w = 2.0 * math.pi * src.base_freq * t;
    return switch (src.timbre) {
        0 => blk: {
            // Bowed string harmonic series with vibrato
            const vib = 0.012 * @sin(2.0 * math.pi * 5.2 * t);
            const wt = w * (1.0 + vib);
            break :blk 0.42 * @sin(wt) + 0.24 * @sin(2.0 * wt + 0.3) + 0.14 * @sin(3.0 * wt) + 0.08 * @sin(4.0 * wt + 0.7);
        },
        1 => blk: {
            // Plucked harp transient repeating every 1024 samples
            const local_n = n % 1024;
            const env = @exp(-@as(f32, @floatFromInt(local_n)) * 0.0045);
            break :blk env * (0.55 * @sin(w) + 0.30 * @sin(2.0 * w) + 0.18 * @sin(3.0 * w + 0.4) + 0.09 * @sin(5.0 * w));
        },
        2 => blk: {
            // Brass chordal swell
            const swell = 0.5 - 0.5 * @cos(2.0 * math.pi * @as(f32, @floatFromInt(n)) / @as(f32, NUM_BLOCKS * fft.HOP_SIZE));
            const s = 0.40 * @sin(w) + 0.32 * @sin(1.5 * w) + 0.22 * @sin(2.0 * w) + 0.15 * @sin(3.0 * w);
            break :blk swell * s;
        },
        else => blk: {
            // Percussive woodblock / mallet pulse every 768 samples
            const local_n = n % 768;
            const env = @exp(-@as(f32, @floatFromInt(local_n)) * 0.012);
            break :blk env * (0.60 * @sin(w) + 0.35 * @sin(2.756 * w) + 0.20 * @sin(5.404 * w));
        },
    };
}

/// Soft-knee hyperbolic limiter keeping binaural output strictly bounded.
inline fn softLimit(x: f32, triggers: *u32) f32 {
    const ax = @abs(x);
    if (ax > 0.92) {
        triggers.* += 1;
        return x / (1.0 + (ax - 0.92) * 1.4);
    }
    return x;
}

/// Run the full 16-channel 3rd-order Ambisonics Spatial Reverb Pipeline:
///   Sources -> 3rd-order ACN/SN3D Encoding -> 16-ch Partitioned FDL Convolution (in Memory64 `$ir_mem`)
///   -> Cross-Channel Scattering -> Head-Tracking Wigner-D Rotation -> Dual-Band Max-rE 12-Speaker Decode
///   -> Binaural ITD/ILD Downmix -> Blake3 Streaming Checksum.
pub fn runSpatialPipeline(
    alloc: std.mem.Allocator,
    fft_engine: *const fft.Fft256,
    decoder: *const sh.DualBandDecoder,
    hasher: *std.crypto.hash.Blake3,
) !RenderStats {
    const sources = [NUM_SOURCES]MovingSource{
        .{ .base_freq = 220.0, .orbit_radius = 2.4, .orbit_speed = 0.85, .elev_amp = 0.32, .elev_speed = 0.5, .phase0 = 0.0, .timbre = 0 },
        .{ .base_freq = 329.63, .orbit_radius = 3.1, .orbit_speed = -0.62, .elev_amp = 0.45, .elev_speed = 0.7, .phase0 = 1.57, .timbre = 1 },
        .{ .base_freq = 146.83, .orbit_radius = 4.2, .orbit_speed = 0.38, .elev_amp = 0.22, .elev_speed = 0.3, .phase0 = 3.14, .timbre = 2 },
        .{ .base_freq = 587.33, .orbit_radius = 1.8, .orbit_speed = -1.15, .elev_amp = 0.55, .elev_speed = 0.9, .phase0 = 4.71, .timbre = 3 },
    };

    // Allocate 16-channel FDL ring buffer: [NUM_PARTITIONS][NUM_CH][FFT_SIZE] for Re and Im
    const fdl_re = try alloc.alloc([sh.NUM_CH][fft.FFT_SIZE]f32, room.NUM_PARTITIONS);
    const fdl_im = try alloc.alloc([sh.NUM_CH][fft.FFT_SIZE]f32, room.NUM_PARTITIONS);
    for (0..room.NUM_PARTITIONS) |p| {
        for (0..sh.NUM_CH) |c| {
            @memset(&fdl_re[p][c], 0.0);
            @memset(&fdl_im[p][c], 0.0);
        }
    }

    // Overlap-save previous input half-block per channel (128 samples)
    var prev_in: [sh.NUM_CH][fft.HOP_SIZE]f32 = undefined;
    var cur_in: [sh.NUM_CH][fft.HOP_SIZE]f32 = undefined;
    var wet_block: [sh.NUM_CH][fft.HOP_SIZE]f32 = undefined;
    for (0..sh.NUM_CH) |c| {
        @memset(&prev_in[c], 0.0);
        @memset(&cur_in[c], 0.0);
        @memset(&wet_block[c], 0.0);
    }

    var acc_re: [fft.FFT_SIZE]f32 = undefined;
    var acc_im: [fft.FFT_SIZE]f32 = undefined;
    var fft_re: [fft.FFT_SIZE]f32 = undefined;
    var fft_im: [fft.FFT_SIZE]f32 = undefined;

    // ITD circular delay buffers per virtual speaker (16-sample ring)
    var itd_ring: [sh.NUM_SPEAKERS][16]f32 = undefined;
    for (0..sh.NUM_SPEAKERS) |s| @memset(&itd_ring[s], 0.0);
    var itd_wr: usize = 0;

    var xover = Crossover16.init(700.0);
    var fdl_head: usize = 0;

    var stats = RenderStats{
        .binaural_rms_l = 0.0,
        .binaural_rms_r = 0.0,
        .peak_level = 0.0,
        .order_energy = @splat(0.0),
        .limiter_triggers = 0,
        .blocks_rendered = 0,
    };

    var pcm_block: [fft.HOP_SIZE * 2]i16 = undefined;

    for (0..NUM_BLOCKS) |blk| {
        const blk_sample0 = blk * fft.HOP_SIZE;

        // 1. Encode 4 moving 3D sources into the 16-channel 3rd-order Ambisonics input bus
        for (0..sh.NUM_CH) |c| @memset(&cur_in[c], 0.0);

        // Compute block-rate source spatialization weights + sample-rate linear interpolation
        var sh_start: [NUM_SOURCES][sh.NUM_CH]f32 = undefined;
        var sh_step: [NUM_SOURCES][sh.NUM_CH]f32 = undefined;
        const inv_hop: f32 = 1.0 / @as(f32, fft.HOP_SIZE);

        for (0..NUM_SOURCES) |si| {
            const src = sources[si];
            const t0 = @as(f32, @floatFromInt(blk_sample0)) / room.SAMPLE_RATE;
            const t1 = @as(f32, @floatFromInt(blk_sample0 + fft.HOP_SIZE)) / room.SAMPLE_RATE;

            const az0 = src.phase0 + src.orbit_speed * t0;
            const el0 = src.elev_amp * @sin(src.elev_speed * t0 + src.phase0);
            const az1 = src.phase0 + src.orbit_speed * t1;
            const el1 = src.elev_amp * @sin(src.elev_speed * t1 + src.phase0);

            const dist_atten = 1.0 / (0.8 + 0.25 * src.orbit_radius);
            const g0 = sh.evalFromAngles(az0, el0);
            const g1 = sh.evalFromAngles(az1, el1);
            for (0..sh.NUM_CH) |c| {
                sh_start[si][c] = g0[c] * dist_atten;
                sh_step[si][c] = (g1[c] - g0[c]) * dist_atten * inv_hop;
            }
        }

        for (0..fft.HOP_SIZE) |i| {
            const n = blk_sample0 + i;
            const fi: f32 = @floatFromInt(i);
            for (0..NUM_SOURCES) |si| {
                const s_val = synthSourceSample(sources[si], n);
                for (0..sh.NUM_CH) |c| {
                    cur_in[c][i] += s_val * (sh_start[si][c] + sh_step[si][c] * fi);
                }
            }
        }

        // 2. Overlap-Save forward FFT into current FDL ring slot for all 16 channels
        for (0..sh.NUM_CH) |c| {
            @memcpy(fft_re[0..fft.HOP_SIZE], &prev_in[c]);
            @memcpy(fft_re[fft.HOP_SIZE..fft.FFT_SIZE], &cur_in[c]);
            @memset(&fft_im, 0.0);
            fft_engine.forward(&fft_re, &fft_im);
            fdl_re[fdl_head][c] = fft_re;
            fdl_im[fdl_head][c] = fft_im;
            prev_in[c] = cur_in[c];
        }

        // 3. Partitioned 16-channel FDL convolution reading IR spectra from Memory64 `$ir_mem`
        for (0..sh.NUM_CH) |c| {
            @memset(&acc_re, 0.0);
            @memset(&acc_im, 0.0);

            // Direct 24-partition directional IR convolution via Relaxed-SIMD multi-memory kernel
            for (0..room.NUM_PARTITIONS) |p| {
                const ring_idx = (fdl_head + room.NUM_PARTITIONS - p) % room.NUM_PARTITIONS;
                const slot: u64 = @intCast(c * room.NUM_PARTITIONS + p);
                room.ir_mem_cma_spec(
                    slot,
                    &fdl_re[ring_idx][c],
                    &fdl_im[ring_idx][c],
                    &acc_re,
                    &acc_im,
                );
            }

            // Cross-channel acoustic scattering coupling (neighboring Ambisonic orders)
            const scatter_ring = (fdl_head + room.NUM_PARTITIONS - 2) % room.NUM_PARTITIONS;
            const neighbor_a = (c + 1) % sh.NUM_CH;
            const neighbor_b = (c + 5) % sh.NUM_CH;
            room.ir_mem_cma_scaled(
                room.SCATTER_SLOT_BASE + @as(u64, @intCast(c)),
                &fdl_re[scatter_ring][neighbor_a],
                &fdl_im[scatter_ring][neighbor_a],
                &acc_re,
                &acc_im,
                0.085,
            );
            room.ir_mem_cma_scaled(
                room.SCATTER_SLOT_BASE + 16 + @as(u64, @intCast(c)),
                &fdl_re[scatter_ring][neighbor_b],
                &fdl_im[scatter_ring][neighbor_b],
                &acc_re,
                &acc_im,
                0.055,
            );

            // Overlap-Save IFFT: keep second half [HOP_SIZE .. FFT_SIZE]
            fft_engine.inverse(&acc_re, &acc_im);
            for (0..fft.HOP_SIZE) |i| {
                // Blend 28% dry direct spatialized field + 72% convolved directional room IR
                wet_block[c][i] = 0.28 * cur_in[c][i] + 0.72 * acc_re[fft.HOP_SIZE + i];
            }
        }

        fdl_head = (fdl_head + 1) % room.NUM_PARTITIONS;

        // 4. Head-tracking 3rd-order Wigner-D Ambisonic Rotation (smooth listener head motion)
        const blk_t = @as(f32, @floatFromInt(blk)) * 0.085;
        const yaw = 0.65 * @sin(blk_t);
        const pitch = 0.22 * @cos(blk_t * 0.7);
        const roll = 0.14 * @sin(blk_t * 1.3);
        const rot = sh.RotMatrix3.fromYawPitchRoll(yaw, pitch, roll);

        // 5. Dual-band basic + max-rE 12-speaker decode + binaural ITD/ILD downmix
        for (0..fft.HOP_SIZE) |i| {
            var frame_in: [sh.NUM_CH]f32 = undefined;
            for (0..sh.NUM_CH) |c| {
                frame_in[c] = wet_block[c][i];
            }

            const rotated = rot.apply(&frame_in);

            // Track per-order Ambisonic soundfield energy
            stats.order_energy[0] += rotated[0] * rotated[0];
            stats.order_energy[1] += rotated[1] * rotated[1] + rotated[2] * rotated[2] + rotated[3] * rotated[3];
            var e2: f32 = 0.0;
            for (4..9) |c| e2 += rotated[c] * rotated[c];
            stats.order_energy[2] += e2;
            var e3: f32 = 0.0;
            for (9..16) |c| e3 += rotated[c] * rotated[c];
            stats.order_energy[3] += e3;

            var lo_band: [sh.NUM_CH]f32 = undefined;
            var hi_band: [sh.NUM_CH]f32 = undefined;
            xover.split(&rotated, &lo_band, &hi_band);

            const spk = decoder.decodeDualBand(&lo_band, &hi_band);

            var out_l: f32 = 0.0;
            var out_r: f32 = 0.0;
            for (0..sh.NUM_SPEAKERS) |s| {
                itd_ring[s][itd_wr] = spk[s];
                const rd_l = (itd_wr + 16 - decoder.itd_l[s]) & 15;
                const rd_r = (itd_wr + 16 - decoder.itd_r[s]) & 15;
                out_l += itd_ring[s][rd_l] * decoder.bin_l[s];
                out_r += itd_ring[s][rd_r] * decoder.bin_r[s];
            }
            itd_wr = (itd_wr + 1) & 15;

            out_l = softLimit(out_l, &stats.limiter_triggers);
            out_r = softLimit(out_r, &stats.limiter_triggers);

            stats.binaural_rms_l += out_l * out_l;
            stats.binaural_rms_r += out_r * out_r;
            const pk = @max(@abs(out_l), @abs(out_r));
            if (pk > stats.peak_level) stats.peak_level = pk;

            // Quantize to 16-bit PCM for deterministic acoustic bitstream hashing
            const ql = math.clamp(out_l * 16384.0, -32767.0, 32767.0);
            const qr = math.clamp(out_r * 16384.0, -32767.0, 32767.0);
            pcm_block[i * 2] = @intFromFloat(@round(ql));
            pcm_block[i * 2 + 1] = @intFromFloat(@round(qr));
        }

        // Stream quantized stereo PCM block into Blake3
        hasher.update(std.mem.sliceAsBytes(&pcm_block));
        stats.blocks_rendered += 1;
    }

    const total_samples: f32 = @floatFromInt(NUM_BLOCKS * fft.HOP_SIZE);
    stats.binaural_rms_l = @sqrt(stats.binaural_rms_l / total_samples);
    stats.binaural_rms_r = @sqrt(stats.binaural_rms_r / total_samples);
    return stats;
}
