const M: usize = 24;
const K: usize = 32;
const N: usize = 24;

var mat_a_raw: [M * K]i8 = undefined;
var mat_a: [M * K]i8 = undefined;
var mat_b: [K * N]i8 = undefined;
var bias: [N]i32 = undefined;
var mult: [N]i32 = undefined;
var out_q: [M * N]i8 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0xdeadbeef;
    var i: usize = 0;
    while (i < M * K) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const v: i32 = @as(i32, @intCast((seed >> 24) & 127)) -% 64;
        mat_a_raw[i] = @truncate(v);
    }
    i = 0;
    while (i < K * N) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const v: i32 = @as(i32, @intCast((seed >> 24) & 127)) -% 64;
        mat_b[i] = @truncate(v);
    }
    i = 0;
    while (i < N) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        bias[i] = @as(i32, @intCast((seed >> 20) & 255)) -% 128;
        mult[i] = 17 +% @as(i32, @intCast((seed >> 28) & 15));
    }

    @memcpy(&mat_a, &mat_a_raw);

    var r: usize = 0;
    while (r < M) : (r += 1) {
        var c: usize = 0;
        while (c < N) : (c += 1) {
            var sum: i32 = bias[c];
            var k: usize = 0;
            while (k < K) : (k += 1) {
                sum +%= @as(i32, mat_a[r * K + k]) *% @as(i32, mat_b[k * N + c]);
            }
            var q = @divTrunc(sum *% mult[c], 4096);
            if (q < -128) q = -128;
            if (q > 127) q = 127;
            out_q[r * N + c] = @truncate(q);
        }
    }

    var acc: u32 = 2166136261;
    i = 0;
    while (i < M * N) : (i += 1) {
        const b: u8 = @bitCast(out_q[i]);
        acc = (acc ^ @as(u32, b)) *% 16777619;
    }
    return acc;
}
