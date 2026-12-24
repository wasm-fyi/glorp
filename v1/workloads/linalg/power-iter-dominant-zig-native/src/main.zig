const N: usize = 24;
const SCALE: i32 = 1024;

var mat: [N * N]i32 = undefined;
var vec_cur: [N]i32 = undefined;
var vec_nxt: [N]i32 = undefined;

fn absI32(v: i32) i32 {
    return if (v < 0) -%v else v;
}

export fn benchmark() u32 {
    var seed: u32 = 0xabcdef01;
    var r: usize = 0;
    while (r < N) : (r += 1) {
        var c: usize = r;
        while (c < N) : (c += 1) {
            seed = seed *% 1664525 +% 1013904223;
            const v: i32 = @as(i32, @intCast((seed >> 24) & 31)) +% 4;
            mat[r * N + c] = v;
            mat[c * N + r] = v;
        }
        mat[r * N + r] +%= 120 +% @as(i32, @intCast(r * 3));
        vec_cur[r] = SCALE;
    }

    var rayleigh: i32 = 0;
    var iter: u32 = 0;
    while (iter < 32) : (iter += 1) {
        var max_abs: i32 = 1;
        var num: i32 = 0;
        var den: i32 = 1;
        r = 0;
        while (r < N) : (r += 1) {
            var sum: i32 = 0;
            var c: usize = 0;
            while (c < N) : (c += 1) {
                sum +%= @divTrunc(mat[r * N + c] *% vec_cur[c], 64);
            }
            vec_nxt[r] = sum;
            const a = absI32(sum);
            if (a > max_abs) max_abs = a;
            num +%= @divTrunc(vec_cur[r] *% sum, 256);
            den +%= @divTrunc(vec_cur[r] *% vec_cur[r], 256);
        }
        if (den == 0) den = 1;
        rayleigh = @divTrunc(num *% 64, den);

        r = 0;
        while (r < N) : (r += 1) {
            vec_nxt[r] = @divTrunc(vec_nxt[r] *% SCALE, max_abs);
        }
        @memcpy(&vec_cur, &vec_nxt);
    }

    var acc: u32 = 2166136261 ^ @as(u32, @bitCast(rayleigh));
    r = 0;
    while (r < N) : (r += 1) {
        acc = (acc ^ @as(u32, @bitCast(vec_cur[r]))) *% 16777619;
    }
    return acc;
}
