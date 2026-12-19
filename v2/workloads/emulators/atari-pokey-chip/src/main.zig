const std = @import("std");
const pokey_mod = @import("pokey.zig");

const Pokey = pokey_mod.Pokey;

const SAMPLE_BUF_LEN = 2048;
var pcm_buf: [SAMPLE_BUF_LEN]i16 = @splat(0);

const RegWrite = struct {
    addr: u4,
    val: u8,
};

const FrameEvent = struct {
    frames: u16,
    writes: []const RegWrite,
};

// Scene 1: 16-bit 1.79MHz bassline (Ch1+Ch2 joined) + Poly4/Poly5 percussion (Ch3/Ch4)
const scene_bassline = [_]FrameEvent{
    .{
        .frames = 4,
        .writes = &.{
            .{ .addr = 0xF, .val = 0x03 }, // SKCTL normal
            .{ .addr = 0x8, .val = 0x50 }, // AUDCTL: 1.79MHz Ch1 + join Ch1+2
            .{ .addr = 0x0, .val = 0xA4 }, // AUDF1 low
            .{ .addr = 0x2, .val = 0x1A }, // AUDF2 high
            .{ .addr = 0x1, .val = 0x00 }, // AUDC1 silent
            .{ .addr = 0x3, .val = 0xAC }, // AUDC2 pure tone vol 12
            .{ .addr = 0x4, .val = 0x1F }, // AUDF3 hi-hat
            .{ .addr = 0x5, .val = 0x28 }, // AUDC3 poly5+poly4 vol 8
            .{ .addr = 0x6, .val = 0x58 }, // AUDF4 kick
            .{ .addr = 0x7, .val = 0x8A }, // AUDC4 poly17 vol 10
            .{ .addr = 0xE, .val = 0x06 }, // IRQEN ch2 + ch4 timers
            .{ .addr = 0x9, .val = 0x00 }, // STIMER
        },
    },
    .{
        .frames = 4,
        .writes = &.{
            .{ .addr = 0x0, .val = 0x38 },
            .{ .addr = 0x2, .val = 0x16 },
            .{ .addr = 0x5, .val = 0x00 },
            .{ .addr = 0x7, .val = 0xA6 },
        },
    },
    .{
        .frames = 4,
        .writes = &.{
            .{ .addr = 0x0, .val = 0xEC },
            .{ .addr = 0x2, .val = 0x11 },
            .{ .addr = 0x5, .val = 0xC9 }, // Poly4 metallic snare
            .{ .addr = 0xB, .val = 0x00 }, // POTGO scan
        },
    },
};

// Scene 2: High-pass filter sweep (Ch1 HPF clocked by Ch3, Ch2 HPF clocked by Ch4) + Poly9 noise
const scene_hpf_sweep = [_]FrameEvent{
    .{
        .frames = 5,
        .writes = &.{
            .{ .addr = 0x8, .val = 0x06 }, // HPF Ch1<-Ch3, Ch2<-Ch4, 64kHz
            .{ .addr = 0x0, .val = 0x3C },
            .{ .addr = 0x1, .val = 0xAE },
            .{ .addr = 0x4, .val = 0x3D }, // Slight detune for phasing sweep
            .{ .addr = 0x5, .val = 0xA0 },
            .{ .addr = 0x2, .val = 0x52 },
            .{ .addr = 0x3, .val = 0xAB },
            .{ .addr = 0x6, .val = 0x53 },
            .{ .addr = 0x7, .val = 0xA0 },
            .{ .addr = 0x9, .val = 0x00 },
        },
    },
    .{
        .frames = 5,
        .writes = &.{
            .{ .addr = 0x8, .val = 0x87 }, // Poly9 + 15kHz + HPF Ch1+2
            .{ .addr = 0x0, .val = 0x18 },
            .{ .addr = 0x1, .val = 0x8D },
            .{ .addr = 0x4, .val = 0x19 },
            .{ .addr = 0x6, .val = 0x29 },
            .{ .addr = 0x7, .val = 0x15 }, // Volume-only DAC step on Ch4
        },
    },
};

fn runSequence(chip: *Pokey, seq: []const FrameEvent, hasher: *std.hash.Fnv1a_64) void {
    // 29830 master cycles per 60 Hz NTSC frame; 40 cycles/sample (~44.7 kHz)
    const cycles_per_frame: u32 = 29830;
    const cycles_per_sample: u32 = 40;

    for (seq) |ev| {
        for (ev.writes) |w| {
            chip.writeReg(w.addr, w.val);
        }
        var f: u16 = 0;
        while (f < ev.frames) : (f += 1) {
            // Dynamic detune modulation on Ch3 for sweep realism
            if ((chip.audctl & 0x04) != 0) {
                chip.writeReg(0x4, chip.audf[2] +% 1);
            }
            const written = chip.stepBlock(cycles_per_frame, cycles_per_sample, &pcm_buf);
            const pcm_bytes = std.mem.sliceAsBytes(pcm_buf[0..written]);
            hasher.update(pcm_bytes);

            const simd_metric = pokey_mod.analyzePcmSimd(pcm_buf[0..written]);
            hasher.update(std.mem.asBytes(&simd_metric));

            // Sample RANDOM, IRQST, ALLPOT, POT0..3 registers
            const regs = [7]u8{
                chip.readReg(0xA),
                chip.readReg(0xE),
                chip.readReg(0x8),
                chip.readReg(0x0),
                chip.readReg(0x1),
                chip.readReg(0x2),
                chip.readReg(0x3),
            };
            hasher.update(&regs);

            // Acknowledge any pending timer IRQs
            const prev_irqen = chip.irqen;
            chip.writeReg(0xE, 0x00);
            chip.writeReg(0xE, prev_irqen);
        }
    }
}

export fn benchmark() u64 {
    @memset(&pcm_buf, 0);

    var chip = Pokey{};
    chip.reset();

    var hasher = std.hash.Fnv1a_64.init();
    runSequence(&chip, &scene_bassline, &hasher);
    runSequence(&chip, &scene_hpf_sweep, &hasher);

    hasher.update(std.mem.asBytes(&chip.irq_edges));
    hasher.update(std.mem.asBytes(&chip.total_cycles));
    return hasher.final();
}
