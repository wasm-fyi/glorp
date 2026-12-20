const std = @import("std");
const simd = @import("idct_simd.zig");

const WIDTH: usize = 128;
const HEIGHT: usize = 128;
const MCU_X: usize = WIDTH / 16; // 8
const MCU_Y: usize = HEIGHT / 16; // 8
const STRIDE: usize = WIDTH * 4;

var rgba_frame: [HEIGHT * STRIDE]u8 = undefined;

fn synthDequantBlock(out: *[64]i16, mcu_idx: usize, blk_idx: usize, is_chroma: bool) void {
    var seed: u32 = @as(u32, @intCast(mcu_idx)) *% 747796405 +% @as(u32, @intCast(blk_idx)) *% 2891336453 +% 1;
    // Synthesize realistic decaying JPEG DCT spectrum
    for (0..8) |v| {
        for (0..8) |u| {
            seed = seed *% 1664525 +% 1013904223;
            const idx = v * 8 + u;
            if (idx == 0) {
                const dc_base: i32 = if (is_chroma) (@as(i32, @intCast(mcu_idx % 7)) - 3) * 28 else (@as(i32, @intCast(mcu_idx % 9)) - 4) * 44;
                out[0] = @intCast(dc_base);
            } else if (u + v <= 5) {
                const freq_decay: i32 = @intCast(u + v + 1);
                const raw: i32 = @intCast(@as(i16, @truncate(@as(i32, @bitCast(seed)) >> 22)));
                out[idx] = @intCast(@divTrunc(raw, freq_decay * (if (is_chroma) @as(i32, 3) else @as(i32, 2))));
            } else {
                out[idx] = 0;
            }
        }
    }
}

export fn benchmark() u64 {
    var y_blocks: [4][64]u8 = undefined;
    var cb_block: [64]u8 = undefined;
    var cr_block: [64]u8 = undefined;
    var dq: [64]i16 = undefined;

    for (0..MCU_Y) |my| {
        for (0..MCU_X) |mx| {
            const mcu_idx = my * MCU_X + mx;
            for (0..4) |b| {
                synthDequantBlock(&dq, mcu_idx, b, false);
                simd.idct8x8Simd(&dq, &y_blocks[b]);
            }
            synthDequantBlock(&dq, mcu_idx, 4, true);
            simd.idct8x8Simd(&dq, &cb_block);
            synthDequantBlock(&dq, mcu_idx, 5, true);
            simd.idct8x8Simd(&dq, &cr_block);

            const frame_off = my * 16 * STRIDE + mx * 16 * 4;
            simd.ycbcr420ToRgbaSimd(
                &y_blocks,
                &cb_block,
                &cr_block,
                rgba_frame[frame_off..],
                STRIDE,
            );
        }
    }

    return std.hash.Fnv1a_64.hash(&rgba_frame);
}
