const std = @import("std");
const dattorro = @import("dattorro.zig");
const corpus = @import("corpus.zig");

const BLOCK_FRAMES: usize = 4096;
var g_heap_buf: [512 * 1024]u8 = undefined;

fn quantizeSample(x: f32) i32 {
    const c = std.math.clamp(x, -4.0, 4.0);
    return @intFromFloat(c * 4194304.0);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    const ok = corpus.verifyPlateImpulseDecay(alloc) catch return 0xDEAD_0001;
    if (!ok) return 0xDEAD_0002;

    const presets = [_]dattorro.DattorroConfig{
        .{
            .sample_rate = 48000.0,
            .pre_delay_ms = 14.0,
            .bandwidth = 0.92,
            .input_diff1 = 0.75,
            .input_diff2 = 0.625,
            .decay = 0.78,
            .decay_diff1 = 0.70,
            .decay_diff2 = 0.50,
            .damping = 0.18,
            .mod_rate_hz = 0.85,
            .mod_excursion_ms = 0.35,
            .wet_mix = 0.45,
        },
        .{
            .sample_rate = 44100.0,
            .pre_delay_ms = 24.0,
            .bandwidth = 0.55,
            .input_diff1 = 0.72,
            .input_diff2 = 0.58,
            .decay = 0.86,
            .decay_diff1 = 0.68,
            .decay_diff2 = 0.52,
            .damping = 0.45,
            .mod_rate_hz = 1.35,
            .mod_excursion_ms = 0.55,
            .wet_mix = 0.65,
        },
        .{
            .sample_rate = 48000.0,
            .pre_delay_ms = 6.0,
            .bandwidth = 0.995,
            .input_diff1 = 0.75,
            .input_diff2 = 0.625,
            .decay = 0.52,
            .decay_diff1 = 0.70,
            .decay_diff2 = 0.50,
            .damping = 0.08,
            .mod_rate_hz = 2.10,
            .mod_excursion_ms = 0.25,
            .wet_mix = 0.38,
        },
    };

    var master_hash = std.hash.XxHash64.init(0x9e3779b97f4a7c15);

    for (presets, 0..) |cfg, p| {
        fba.reset();
        const in_l = alloc.alloc(f32, BLOCK_FRAMES) catch return 0xDEAD_0003;
        const in_r = alloc.alloc(f32, BLOCK_FRAMES) catch return 0xDEAD_0004;
        const out_l = alloc.alloc(f32, BLOCK_FRAMES) catch return 0xDEAD_0005;
        const out_r = alloc.alloc(f32, BLOCK_FRAMES) catch return 0xDEAD_0006;
        const q_pcm = alloc.alloc(i32, 2 * BLOCK_FRAMES) catch return 0xDEAD_0007;

        var plate = dattorro.DattorroPlate.init(alloc, cfg) catch return 0xDEAD_0008;
        corpus.synthExcitation(in_l, in_r, @intCast(p), cfg.sample_rate);
        plate.processBlock(in_l, in_r, out_l, out_r);

        for (0..BLOCK_FRAMES) |i| {
            q_pcm[2 * i] = quantizeSample(out_l[i]);
            q_pcm[2 * i + 1] = quantizeSample(out_r[i]);
        }

        const bytes = std.mem.sliceAsBytes(q_pcm);
        const h = std.hash.XxHash64.hash(@as(u64, p) ^ 0x517cc1b727220a95, bytes);
        master_hash.update(std.mem.asBytes(&h));
        master_hash.update(std.mem.asBytes(&quantizeSample(plate.cross_state[0])));
        master_hash.update(std.mem.asBytes(&quantizeSample(plate.cross_state[1])));
    }

    return master_hash.final();
}
