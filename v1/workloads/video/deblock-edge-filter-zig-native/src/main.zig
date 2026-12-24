// H.264-style boundary-strength conditional deblocking filter across 4x4 edges.

const W = 32;
const H = 32;
const N = W * H;

fn absI32(v: i32) i32 {
    return if (v < 0) -%v else v;
}

fn clampI32(v: i32, lo: i32, hi: i32) i32 {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn filterEdge4(p1: *u8, p0: *u8, q0: *u8, q1: *u8, alpha: i32, beta: i32, tc0: i32) void {
    const ip1: i32 = p1.*;
    const ip0: i32 = p0.*;
    const iq0: i32 = q0.*;
    const iq1: i32 = q1.*;

    if (absI32(ip0 -% iq0) < alpha and absI32(ip1 -% ip0) < beta and absI32(iq1 -% iq0) < beta) {
        const raw_delta = (((iq0 -% ip0) << 2) +% (ip1 -% iq1) +% 4) >> 3;
        const delta = clampI32(raw_delta, -%tc0, tc0);
        p0.* = @intCast(clampI32(ip0 +% delta, 0, 255));
        q0.* = @intCast(clampI32(iq0 -% delta, 0, 255));
    }
}

export fn benchmark() u32 {
    var src: [N]u8 = undefined;
    var img: [N]u8 = undefined;

    var seed: u32 = 0xDEB1_0C44;
    for (0..H) |r| {
        for (0..W) |c| {
            seed = seed *% 1664525 +% 1013904223;
            // Create synthetic 4x4 blockiness artifacts
            const blk_bias = ((r >> 2) * 19 + (c >> 2) * 29) & 127;
            src[r * W + c] = @intCast((blk_bias + ((seed >> 24) & 31)) & 0xFF);
        }
    }

    @memcpy(img[0..N], src[0..N]);

    const alpha: i32 = 24;
    const beta: i32 = 12;

    for (0..4) |pass| {
        const tc0: i32 = 4 +% @as(i32, @intCast(pass));
        // Vertical 4x4 block boundaries
        var x: usize = 4;
        while (x < W) : (x += 4) {
            for (0..H) |y| {
                const idx = y * W + x;
                filterEdge4(&img[idx - 2], &img[idx - 1], &img[idx], &img[idx + 1], alpha, beta, tc0);
            }
        }
        // Horizontal 4x4 block boundaries
        var y: usize = 4;
        while (y < H) : (y += 4) {
            for (0..W) |x2| {
                const idx = y * W + x2;
                filterEdge4(&img[idx - 2 * W], &img[idx - W], &img[idx], &img[idx + W], alpha, beta, tc0);
            }
        }
    }

    var hash: u32 = 0x9E37_79B9;
    for (0..N) |i| {
        hash = (hash *% 16777619) ^ img[i];
    }
    return hash;
}
