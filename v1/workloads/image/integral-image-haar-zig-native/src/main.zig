const W: usize = 64;
const H: usize = 64;
const S: usize = 65;

var frame_raw: [W * H]u8 = undefined;
var frame_cur: [W * H]u8 = undefined;
var sat: [S * S]i32 = undefined;

fn boxSum(x0: usize, y0: usize, x1: usize, y1: usize) i32 {
    return sat[y1 * S + x1] -% sat[y0 * S + x1] -% sat[y1 * S + x0] +% sat[y0 * S + x0];
}

export fn benchmark() u32 {
    var seed: u32 = 0x51a7b3c9;
    var i: usize = 0;
    while (i < W * H) : (i += 1) {
        seed = seed *% 1103515245 +% 12345;
        frame_raw[i] = @truncate((seed >> 16) ^ @as(u32, @intCast((i & 63) *% 3)));
    }
    @memcpy(&frame_cur, &frame_raw);

    i = 0;
    while (i < S * S) : (i += 1) {
        sat[i] = 0;
    }

    var y: usize = 0;
    while (y < H) : (y += 1) {
        var row_sum: i32 = 0;
        var x: usize = 0;
        while (x < W) : (x += 1) {
            row_sum +%= @as(i32, frame_cur[y * W + x]);
            sat[(y + 1) * S + (x + 1)] = sat[y * S + (x + 1)] +% row_sum;
        }
    }

    var acc: u32 = 2166136261;
    const scales = [3]usize{ 4, 8, 12 };
    var si: usize = 0;
    while (si < 3) : (si += 1) {
        const sc = scales[si];
        const half = sc / 2;
        y = 0;
        while (y + sc <= H) : (y += 2) {
            var x: usize = 0;
            while (x + sc <= W) : (x += 2) {
                const left = boxSum(x, y, x + half, y + sc);
                const right = boxSum(x + half, y, x + sc, y + sc);
                const top = boxSum(x, y, x + sc, y + half);
                const bot = boxSum(x, y + half, x + sc, y + sc);
                const resp: u32 = @bitCast((left -% right) ^ (top -% bot));
                acc = (acc ^ resp) *% 16777619;
            }
        }
    }
    return acc;
}
