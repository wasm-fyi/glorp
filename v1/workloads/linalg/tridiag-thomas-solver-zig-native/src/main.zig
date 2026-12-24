const N: usize = 256;
const SCALE: i32 = 1024;

var diag_a: [N]i32 = undefined;
var diag_b: [N]i32 = undefined;
var diag_c: [N]i32 = undefined;
var rhs_init: [N]i32 = undefined;
var rhs_d: [N]i32 = undefined;
var c_prime: [N]i32 = undefined;
var x_sol: [N]i32 = undefined;

export fn benchmark() u32 {
    var acc: u32 = 2166136261;
    var seed: u32 = 0x55aa33cc;

    var trial: u32 = 0;
    while (trial < 16) : (trial += 1) {
        var i: usize = 0;
        while (i < N) : (i += 1) {
            seed = seed *% 1664525 +% 1013904223;
            const sub: i32 = -%@as(i32, @intCast(64 +% ((seed >> 24) & 63)));
            const sup: i32 = -%@as(i32, @intCast(64 +% ((seed >> 16) & 63)));
            diag_a[i] = if (i == 0) 0 else sub;
            diag_c[i] = if (i + 1 == N) 0 else sup;
            diag_b[i] = 1024 +% @as(i32, @intCast((seed >> 8) & 127));
            rhs_init[i] = (@as(i32, @intCast((seed >> 20) & 255)) -% 128) *% 16;
        }

        @memcpy(&rhs_d, &rhs_init);

        // Thomas forward sweep
        var b0 = diag_b[0];
        if (b0 == 0) b0 = 1;
        c_prime[0] = @divTrunc(diag_c[0] *% SCALE, b0);
        rhs_d[0] = @divTrunc(rhs_d[0] *% SCALE, b0);

        i = 1;
        while (i < N) : (i += 1) {
            var denom = diag_b[i] -% @divTrunc(diag_a[i] *% c_prime[i - 1], SCALE);
            if (denom == 0) denom = 1;
            c_prime[i] = @divTrunc(diag_c[i] *% SCALE, denom);
            const num = rhs_d[i] *% SCALE -% diag_a[i] *% rhs_d[i - 1];
            rhs_d[i] = @divTrunc(num, denom);
        }

        // Back substitution
        x_sol[N - 1] = rhs_d[N - 1];
        i = N - 1;
        while (i > 0) {
            i -= 1;
            x_sol[i] = rhs_d[i] -% @divTrunc(c_prime[i] *% x_sol[i + 1], SCALE);
        }

        i = 0;
        while (i < N) : (i += 1) {
            acc = (acc ^ @as(u32, @bitCast(x_sol[i]))) *% 16777619;
        }
    }
    return acc;
}
