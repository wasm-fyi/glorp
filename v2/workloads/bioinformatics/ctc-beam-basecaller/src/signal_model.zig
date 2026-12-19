const std = @import("std");
const softmax = @import("softmax.zig");

pub const NUM_FRAMES: usize = 240;

fn splitMix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

/// Generates realistic Nanopore CTC posterior logits (T x 5) for a template DNA sequence
/// with homopolymer runs, dwell-time blank spikes, and pore transition ambiguity.
pub fn synthesizeReadLogits(
    read_idx: usize,
    out_logits: *[NUM_FRAMES][softmax.NUM_CLASSES]f32,
) void {
    var rng: u64 = 0xC7CBEA1100000001 ^ (@as(u64, read_idx) *% 0x9e3779b97f4a7c15);

    // Construct an underlying sequence with frequent homopolymers (AA, CCC, GGGG, TTTTT)
    var template: [80]u8 = undefined;
    var ti: usize = 0;
    while (ti < template.len) {
        const b: u8 = @intCast((splitMix64(&rng) & 3) + 1);
        const run_len: usize = switch (splitMix64(&rng) % 7) {
            0 => 4,
            1 => 3,
            2 => 2,
            else => 1,
        };
        for (0..run_len) |_| {
            if (ti < template.len) {
                template[ti] = b;
                ti += 1;
            }
        }
    }

    // Emit CTC squiggle frames: each template base gets 2-3 frames with blank separators
    // on homopolymer repeats plus occasional ambiguous frames.
    var frame: usize = 0;
    var prev_base: u8 = 0;
    for (template) |base| {
        if (frame >= NUM_FRAMES) break;

        // If repeating same base (homopolymer), emit a blank spike frame
        if (base == prev_base and frame < NUM_FRAMES) {
            const noise = @as(f32, @floatFromInt(splitMix64(&rng) & 255)) / 255.0;
            out_logits[frame] = .{ 2.8 + noise * 0.6, -1.2, -1.2, -1.2, -1.2 };
            out_logits[frame][base] = 0.4 - noise * 0.3;
            frame += 1;
        }
        if (frame >= NUM_FRAMES) break;

        // Base dwell frames (1-2 frames)
        const dwell: usize = if ((splitMix64(&rng) & 3) == 0) 2 else 1;
        for (0..dwell) |d| {
            if (frame >= NUM_FRAMES) break;
            var logits = [5]f32{ -0.4, -2.5, -2.5, -2.5, -2.5 };
            const r = splitMix64(&rng);
            const conf = 2.6 + (@as(f32, @floatFromInt(r & 127)) / 127.0) * 1.4;
            logits[base] = conf;
            // Add realistic pore crosstalk between purines (A<->G) or pyrimidines (C<->T)
            const alt: u8 = switch (base) {
                1 => 3,
                3 => 1,
                2 => 4,
                else => 2,
            };
            if ((r & 15) == 0) {
                logits[alt] = conf - 0.55; // low-QV ambiguous call
            } else {
                logits[alt] = -0.8 + (@as(f32, @floatFromInt((r >> 8) & 63)) / 63.0);
            }
            if (d > 0) {
                logits[0] = 0.9; // trailing blank transition
            }
            out_logits[frame] = logits;
            frame += 1;
        }
        prev_base = base;
    }

    // Pad remaining tail frames with strong blank emissions
    while (frame < NUM_FRAMES) : (frame += 1) {
        out_logits[frame] = .{ 3.5, -2.0, -2.0, -2.0, -2.0 };
    }
}
