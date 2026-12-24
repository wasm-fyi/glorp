const SIG_LEN: usize = 512;
const TAPS: usize = 16;
const KERNELS: usize = 8;

var sig_src: [SIG_LEN]i32 = undefined;
var sig_buf: [SIG_LEN]i32 = undefined;
var kernels: [KERNELS * TAPS]i32 = undefined;
var out_frame: [SIG_LEN]i32 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x10293847;
    var i: usize = 0;
    while (i < SIG_LEN) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        sig_src[i] = @as(i32, @intCast((seed >> 16) & 511)) -% 256;
    }
    i = 0;
    while (i < KERNELS * TAPS) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        kernels[i] = @as(i32, @intCast((seed >> 20) & 63)) -% 32;
    }

    @memcpy(&sig_buf, &sig_src);

    var acc: u32 = 2166136261;
    var k: usize = 0;
    while (k < KERNELS) : (k += 1) {
        const kbase = k * TAPS;
        var n: usize = 0;
        while (n < SIG_LEN) : (n += 1) {
            var sum: i32 = 0;
            var t: usize = 0;
            while (t < TAPS) : (t += 1) {
                if (n >= t) {
                    sum +%= sig_buf[n - t] *% kernels[kbase + t];
                }
            }
            out_frame[n] = sum >> 4;
        }

        var m: usize = 0;
        while (m < SIG_LEN) : (m += 1) {
            acc = (acc ^ @as(u32, @bitCast(out_frame[m]))) *% 16777619;
        }
    }
    return acc;
}
