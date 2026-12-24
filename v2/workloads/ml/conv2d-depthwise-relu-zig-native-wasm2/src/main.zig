const CH: usize = 4;
const H: usize = 20;
const W: usize = 20;
const OH: usize = 18;
const OW: usize = 18;
const PH: usize = 9;
const PW: usize = 9;

var fmap_src: [CH * H * W]i32 = undefined;
var fmap: [CH * H * W]i32 = undefined;
var kernels: [CH * 9]i32 = undefined;
var conv_out: [CH * OH * OW]i32 = undefined;
var pool_out: [CH * PH * PW]i32 = undefined;

export fn benchmark() u32 {
    var seed: u32 = 0x61728394;
    var i: usize = 0;
    while (i < CH * H * W) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        fmap_src[i] = @as(i32, @intCast((seed >> 24) & 63)) -% 24;
    }
    i = 0;
    while (i < CH * 9) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        kernels[i] = @as(i32, @intCast((seed >> 24) & 15)) -% 7;
    }

    @memcpy(&fmap, &fmap_src);

    // 3x3 depthwise convolution with ReLU6 (scaled by 16 -> [0, 96])
    var ch: usize = 0;
    while (ch < CH) : (ch += 1) {
        const in_base = ch * H * W;
        const k_base = ch * 9;
        const out_base = ch * OH * OW;
        var y: usize = 0;
        while (y < OH) : (y += 1) {
            var x: usize = 0;
            while (x < OW) : (x += 1) {
                var sum: i32 = 0;
                var ky: usize = 0;
                while (ky < 3) : (ky += 1) {
                    var kx: usize = 0;
                    while (kx < 3) : (kx += 1) {
                        sum +%= fmap[in_base + (y + ky) * W + (x + kx)] *% kernels[k_base + ky * 3 + kx];
                    }
                }
                var v = sum >> 2;
                if (v < 0) v = 0;
                if (v > 96) v = 96;
                conv_out[out_base + y * OW + x] = v;
            }
        }

        // 2x2 max-pooling
        const p_base = ch * PH * PW;
        y = 0;
        while (y < PH) : (y += 1) {
            var x: usize = 0;
            while (x < PW) : (x += 1) {
                const a = conv_out[out_base + (y * 2) * OW + (x * 2)];
                const b = conv_out[out_base + (y * 2) * OW + (x * 2 + 1)];
                const c = conv_out[out_base + (y * 2 + 1) * OW + (x * 2)];
                const d = conv_out[out_base + (y * 2 + 1) * OW + (x * 2 + 1)];
                var m = if (a > b) a else b;
                if (c > m) m = c;
                if (d > m) m = d;
                pool_out[p_base + y * PW + x] = m;
            }
        }
    }

    var acc: u32 = 2166136261;
    i = 0;
    while (i < CH * PH * PW) : (i += 1) {
        acc = (acc ^ @as(u32, @bitCast(pool_out[i]))) *% 16777619;
    }
    return acc;
}
