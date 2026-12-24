// Planar YUV 4:2:0 to packed RGB8 conversion using integer BT.601 coefficients.

const W = 64;
const H = 64;
const Y_SIZE = W * H;
const UV_SIZE = (W / 2) * (H / 2);

var g_y_src: [Y_SIZE]u8 = undefined;
var g_y: [Y_SIZE]u8 = undefined;
var g_u: [UV_SIZE]u8 = undefined;
var g_v: [UV_SIZE]u8 = undefined;
var g_rgb: [Y_SIZE * 3]u8 = undefined;

fn clampU8(v: i32) u8 {
    if (v <= 0) return 0;
    if (v >= 255) return 255;
    return @intCast(v);
}

export fn benchmark() u32 {
    var seed: u32 = 0x7004_2000;
    for (0..Y_SIZE) |i| {
        seed = seed *% 1664525 +% 1013904223;
        g_y_src[i] = @intCast(16 + ((seed >> 24) % 220));
    }
    for (0..UV_SIZE) |i| {
        seed = seed *% 1664525 +% 1013904223;
        g_u[i] = @intCast(16 + ((seed >> 24) % 224));
        seed = seed *% 1664525 +% 1013904223;
        g_v[i] = @intCast(16 + ((seed >> 24) % 224));
    }

    @memcpy(g_y[0..Y_SIZE], g_y_src[0..Y_SIZE]);

    var hash: u32 = 0x811C_9DC5;
    for (0..3) |frame| {
        for (0..H) |row| {
            const uv_row = (row >> 1) * (W / 2);
            const y_row = row * W;
            for (0..W) |col| {
                const yv: i32 = @as(i32, g_y[y_row + col]) -% 16 +% @as(i32, @intCast(frame));
                const uv_idx = uv_row + (col >> 1);
                const u: i32 = @as(i32, g_u[uv_idx]) -% 128;
                const v: i32 = @as(i32, g_v[uv_idx]) -% 128;

                const c = 298 *% yv;
                const r = (c +% 409 *% v +% 128) >> 8;
                const g = (c -% 100 *% u -% 208 *% v +% 128) >> 8;
                const b = (c +% 516 *% u +% 128) >> 8;

                const out_idx = (y_row + col) * 3;
                g_rgb[out_idx] = clampU8(r);
                g_rgb[out_idx + 1] = clampU8(g);
                g_rgb[out_idx + 2] = clampU8(b);
            }
        }
        var i: usize = 0;
        while (i < Y_SIZE * 3) : (i += 19) {
            hash = (hash *% 16777619) ^ g_rgb[i];
        }
    }
    return hash;
}
