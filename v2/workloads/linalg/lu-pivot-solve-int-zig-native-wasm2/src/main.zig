const N: usize = 16;
const SCALE: i32 = 256;

var mat_orig: [N * N]i32 = undefined;
var mat: [N * N]i32 = undefined;
var rhs: [N]i32 = undefined;
var sol: [N]i32 = undefined;

fn absI32(v: i32) i32 {
    return if (v < 0) -%v else v;
}

export fn benchmark() u32 {
    var acc: u32 = 2166136261;
    var seed: u32 = 0x13579bdf;

    var trial: u32 = 0;
    while (trial < 12) : (trial += 1) {
        var r: usize = 0;
        while (r < N) : (r += 1) {
            var diag_sum: i32 = 0;
            var c: usize = 0;
            while (c < N) : (c += 1) {
                seed = seed *% 1664525 +% 1013904223;
                const v: i32 = @as(i32, @intCast((seed >> 24) & 31)) -% 16;
                mat_orig[r * N + c] = v *% 4;
                diag_sum +%= absI32(v *% 4);
            }
            mat_orig[r * N + r] = diag_sum +% 128;
            rhs[r] = (@as(i32, @intCast(r +% 1)) *% SCALE);
        }

        @memcpy(&mat, &mat_orig);

        // Partial-pivoting scaled LU elimination
        var k: usize = 0;
        while (k < N) : (k += 1) {
            var piv = k;
            var max_v = absI32(mat[k * N + k]);
            var i: usize = k + 1;
            while (i < N) : (i += 1) {
                const av = absI32(mat[i * N + k]);
                if (av > max_v) {
                    max_v = av;
                    piv = i;
                }
            }
            if (piv != k) {
                var c: usize = 0;
                while (c < N) : (c += 1) {
                    const tmp = mat[k * N + c];
                    mat[k * N + c] = mat[piv * N + c];
                    mat[piv * N + c] = tmp;
                }
                const tr = rhs[k];
                rhs[k] = rhs[piv];
                rhs[piv] = tr;
            }

            var pivot_val = mat[k * N + k];
            if (pivot_val == 0) pivot_val = 1;
            i = k + 1;
            while (i < N) : (i += 1) {
                const factor = @divTrunc(mat[i * N + k] *% SCALE, pivot_val);
                mat[i * N + k] = factor;
                var c: usize = k + 1;
                while (c < N) : (c += 1) {
                    mat[i * N + c] -%= @divTrunc(factor *% mat[k * N + c], SCALE);
                }
                rhs[i] -%= @divTrunc(factor *% rhs[k], SCALE);
            }
        }

        // Back-substitution
        var idx: usize = N;
        while (idx > 0) {
            idx -= 1;
            var sum = rhs[idx] *% SCALE;
            var c: usize = idx + 1;
            while (c < N) : (c += 1) {
                sum -%= mat[idx * N + c] *% sol[c];
            }
            var d = mat[idx * N + idx];
            if (d == 0) d = 1;
            sol[idx] = @divTrunc(sum, d);
            acc = (acc ^ @as(u32, @bitCast(sol[idx]))) *% 16777619;
        }
    }
    return acc;
}
