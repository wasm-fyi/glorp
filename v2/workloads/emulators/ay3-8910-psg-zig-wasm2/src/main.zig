const std = @import("std");
const Ay38910 = @import("ay3_8910.zig").Ay38910;
const applyTrackFrame = @import("music_seq.zig").applyTrackFrame;

const NUM_FRAMES: usize = 64;
const SAMPLES_PER_FRAME: usize = 440; // ~22.05 kHz at 50 Hz frame rate
const TICKS_PER_SAMPLE: usize = 10; // ~220.5 kHz PSG tick clock

var g_psg: Ay38910 = .{};
var g_pcm: [NUM_FRAMES * SAMPLES_PER_FRAME]i16 = @splat(0);

export fn benchmark() u64 {
    g_psg.reset();

    var out_idx: usize = 0;
    var non_zero_samples: u32 = 0;

    var f: usize = 0;
    while (f < NUM_FRAMES) : (f += 1) {
        applyTrackFrame(&g_psg, f);

        var s: usize = 0;
        while (s < SAMPLES_PER_FRAME) : (s += 1) {
            var acc: i32 = 0;
            var t: usize = 0;
            while (t < TICKS_PER_SAMPLE) : (t += 1) {
                acc += g_psg.tick();
            }
            const avg: i16 = @intCast(@divTrunc(acc, @as(i32, TICKS_PER_SAMPLE)));
            if (avg != 0) non_zero_samples +%= 1;
            g_pcm[out_idx] = avg;
            out_idx += 1;
        }
    }

    if (non_zero_samples == 0) return 0;

    var hasher = std.hash.XxHash64.init(0x8910_A730_2026_0001);
    hasher.update(std.mem.sliceAsBytes(&g_pcm));
    hasher.update(&g_psg.regs);
    hasher.update(std.mem.asBytes(&g_psg.noise_lfsr));
    return hasher.final();
}
