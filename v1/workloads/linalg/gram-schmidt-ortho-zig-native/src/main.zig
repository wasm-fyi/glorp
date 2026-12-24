const NVEC: usize = 12;
const DIM: usize = 16;
const SCALE: i32 = 256;

var basis_in: [NVEC * DIM]i32 = undefined;
var basis_q: [NVEC * DIM]i32 = undefined;

fn isqrt32(n: u32) i32 {
    if (n == 0) return 1;
    var x: u32 = n;
    var y: u32 = (x + 1) >> 1;
    while (y < x) {
        x = y;
        y = (x + n / x) >> 1;
    }
    return if (x == 0) 1 else @intCast(x);
}

export fn benchmark() u32 {
    var seed: u32 = 0x42424242;
    var v: usize = 0;
    while (v < NVEC) : (v += 1) {
        var d: usize = 0;
        while (d < DIM) : (d += 1) {
            seed = seed *% 1664525 +% 1013904223;
            var val: i32 = @as(i32, @intCast((seed >> 24) & 63)) -% 32;
            if (v == d) val +%= 180;
            basis_in[v * DIM + d] = val;
        }
    }

    @memcpy(&basis_q, &basis_in);

    // Modified Gram-Schmidt in fixed-point
    var i: usize = 0;
    while (i < NVEC) : (i += 1) {
        var norm2: i32 = 0;
        var d: usize = 0;
        while (d < DIM) : (d += 1) {
            const x = basis_q[i * DIM + d];
            norm2 +%= @divTrunc(x *% x, 64);
        }
        const norm_val = isqrt32(@intCast(if (norm2 > 0) norm2 else 1));
        d = 0;
        while (d < DIM) : (d += 1) {
            basis_q[i * DIM + d] = @divTrunc(basis_q[i * DIM + d] *% SCALE, norm_val *% 8);
        }

        var j: usize = i + 1;
        while (j < NVEC) : (j += 1) {
            var dot: i32 = 0;
            d = 0;
            while (d < DIM) : (d += 1) {
                dot +%= basis_q[i * DIM + d] *% basis_q[j * DIM + d];
            }
            const proj = @divTrunc(dot, SCALE *% SCALE);
            d = 0;
            while (d < DIM) : (d += 1) {
                basis_q[j * DIM + d] -%= proj *% basis_q[i * DIM + d];
            }
        }
    }

    var acc: u32 = 2166136261;
    var k: usize = 0;
    while (k < NVEC * DIM) : (k += 1) {
        acc = (acc ^ @as(u32, @bitCast(basis_q[k]))) *% 16777619;
    }
    return acc;
}
