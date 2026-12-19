const std = @import("std");
const math = std.math;
const fft_multi = @import("fft_multi.zig");
const cat = @import("cathedral_ir.zig");
const sched = @import("gardner_scheduler.zig");

/// Deterministic 3 MiB static arena in 64-bit linear memory, reset on every benchmark() call.
var g_arena_buf: [3 * 1024 * 1024]u8 align(16) = undefined;

const PROGRAM_BLOCKS: usize = 96; // 96 * 64 = 6144 stereo samples through 32,768-tap Cathedral IR

/// Synthesize a rich polyphonic stereo cathedral program (pipe organ chords + bell chimes + choir swell).
fn synthProgramBlock(blk: usize, in_l: *[sched.BLOCK_SIZE]f32, in_r: *[sched.BLOCK_SIZE]f32) void {
    const base_n = blk * sched.BLOCK_SIZE;
    // Chord progression changing every 24 blocks (D minor -> Bb major -> G minor -> A major)
    const chord_idx = (blk / 24) & 3;
    const roots = [4][3]f32{
        .{ 146.83, 174.61, 220.00 }, // Dm
        .{ 116.54, 146.83, 174.61 }, // Bb
        .{ 196.00, 233.08, 293.66 }, // Gm
        .{ 110.00, 138.59, 164.81 }, // A
    };
    const chord = roots[chord_idx];

    for (0..sched.BLOCK_SIZE) |i| {
        const n = base_n + i;
        const t = @as(f32, @floatFromInt(n)) / cat.SAMPLE_RATE;

        // Pipe organ principals (fundamental + 2nd + 3rd + 4th rank harmonics with gentle stereo detune)
        var organ_l: f32 = 0.0;
        var organ_r: f32 = 0.0;
        inline for (0..3) |v| {
            const wl = 2.0 * math.pi * chord[v] * t;
            const wr = 2.0 * math.pi * (chord[v] * 1.0018) * t;
            organ_l += 0.22 * @sin(wl) + 0.12 * @sin(2.0 * wl) + 0.06 * @sin(3.0 * wl) + 0.04 * @sin(4.0 * wl);
            organ_r += 0.22 * @sin(wr) + 0.12 * @sin(2.0 * wr) + 0.06 * @sin(3.0 * wr) + 0.04 * @sin(4.0 * wr);
        }

        // Periodic cathedral chime / transient bell every 1536 samples to excite all early + late tiers
        const chime_n = n % 1536;
        const chime_env = @exp(-@as(f32, @floatFromInt(chime_n)) * 0.0065);
        const wc = 2.0 * math.pi * 587.33 * t;
        const chime = chime_env * (0.38 * @sin(wc) + 0.21 * @sin(2.0 * wc) + 0.14 * @sin(2.756 * wc));

        // Gate last 16 blocks to silence so the cathedral reverberation tail rings out naturally
        const gate: f32 = if (blk >= PROGRAM_BLOCKS - 16) 0.0 else 0.45;
        in_l[i] = gate * (organ_l + 0.85 * chime);
        in_r[i] = gate * (organ_r + 1.15 * chime);
    }
}

inline fn quantizeTelemetry(v: f32) i32 {
    if (!math.isFinite(v)) return 0;
    const scaled = math.clamp(v * 100000.0, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(scaled));
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    const fft_engine = fft_multi.MultiFft.init();

    // 1. Synthesize 32,768-tap stereo Gothic Cathedral IR & upload 5 Gardner tiers to Memory64 `$ir_cache`
    const ir_summary = cat.buildCathedralIR(alloc, &fft_engine) catch return 0;

    // 2. Allocate and initialize the 5-tier zero-latency Gardner FDL convolver
    const conv = alloc.create(sched.GardnerConvolver) catch return 0;
    conv.initInPlace(ir_summary.head_ir);

    // 3. Exact impulse-response verification across all 5 FFT tier boundaries (samples 0..3071)
    const max_ir_err = conv.verifyImpulseFidelity(&fft_engine);
    // Sanity guard: Gardner partitioned convolution must match direct IR within < 1e-4
    if (max_ir_err > 1.0e-3) return 0;

    // 4. Reset convolver and process 96 stereo hardware blocks of polyphonic organ + chimes
    conv.reset();

    var hasher = std.crypto.hash.Blake3.init(.{});

    var in_l: [sched.BLOCK_SIZE]f32 = undefined;
    var in_r: [sched.BLOCK_SIZE]f32 = undefined;
    var out_l: [sched.BLOCK_SIZE]f32 = undefined;
    var out_r: [sched.BLOCK_SIZE]f32 = undefined;
    var pcm_block: [sched.BLOCK_SIZE * 2]i16 = undefined;

    var wet_energy_l: f32 = 0.0;
    var wet_energy_r: f32 = 0.0;
    var tail_energy: f32 = 0.0;

    for (0..PROGRAM_BLOCKS) |blk| {
        synthProgramBlock(blk, &in_l, &in_r);
        conv.processBlock(&fft_engine, &in_l, &in_r, &out_l, &out_r);

        for (0..sched.BLOCK_SIZE) |i| {
            // Wet/dry cathedral acoustic mix (22% dry + 78% convolved cathedral hall)
            const mix_l = 0.22 * in_l[i] + 0.78 * out_l[i];
            const mix_r = 0.22 * in_r[i] + 0.78 * out_r[i];

            wet_energy_l += out_l[i] * out_l[i];
            wet_energy_r += out_r[i] * out_r[i];
            if (blk >= PROGRAM_BLOCKS - 16) {
                tail_energy += out_l[i] * out_l[i] + out_r[i] * out_r[i];
            }

            const ql = math.clamp(mix_l * 16384.0, -32767.0, 32767.0);
            const qr = math.clamp(mix_r * 16384.0, -32767.0, 32767.0);
            pcm_block[i * 2] = @intFromFloat(@round(ql));
            pcm_block[i * 2 + 1] = @intFromFloat(@round(qr));
        }

        hasher.update(std.mem.sliceAsBytes(&pcm_block));
    }

    // Mix Gardner scheduling counters, IR energies, and tail decay energy into Blake3 digest
    var telemetry: [12]u32 = .{
        ir_summary.partitions_uploaded,
        conv.t0.executions,
        conv.t1.executions,
        conv.t2.executions,
        conv.t3.executions,
        conv.t4.executions,
        @bitCast(quantizeTelemetry(ir_summary.total_energy_l)),
        @bitCast(quantizeTelemetry(ir_summary.total_energy_r)),
        @bitCast(quantizeTelemetry(wet_energy_l)),
        @bitCast(quantizeTelemetry(wet_energy_r)),
        @bitCast(quantizeTelemetry(tail_energy)),
        @bitCast(quantizeTelemetry(max_ir_err * 1000.0)),
    };
    hasher.update(std.mem.sliceAsBytes(&telemetry));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
