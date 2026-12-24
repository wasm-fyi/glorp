const NODES: usize = 64;
const REST_LEN: i32 = 128;

var x_cur: [NODES]i32 = undefined;
var x_prev: [NODES]i32 = undefined;

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < NODES) : (i += 1) {
        const base: i32 = @intCast(i * 128);
        const sag: i32 = if (i == 0 or i + 1 == NODES) 0 else @as(i32, @intCast((i & 7) * 20)) -% 70;
        x_cur[i] = base +% sag;
    }
    @memcpy(&x_prev, &x_cur);

    var frame: u32 = 0;
    while (frame < 40) : (frame += 1) {
        // Verlet prediction for interior masses
        i = 1;
        while (i + 1 < NODES) : (i += 1) {
            const vel = x_cur[i] -% x_prev[i];
            x_prev[i] = x_cur[i];
            x_cur[i] +%= vel +% 2; // small external force
        }

        // Iterative distance-constraint projection (PBD relaxation)
        var iter: u32 = 0;
        while (iter < 12) : (iter += 1) {
            i = 0;
            while (i + 1 < NODES) : (i += 1) {
                const diff = x_cur[i + 1] -% x_cur[i];
                const err = diff -% REST_LEN;
                const corr = err >> 1;
                if (i == 0) {
                    x_cur[i + 1] -%= err;
                } else if (i + 2 == NODES) {
                    x_cur[i] +%= err;
                } else {
                    x_cur[i] +%= corr;
                    x_cur[i + 1] -%= corr;
                }
            }
        }
    }

    var acc: u32 = 2166136261;
    i = 0;
    while (i < NODES) : (i += 1) {
        acc = (acc ^ @as(u32, @bitCast(x_cur[i]))) *% 16777619;
    }
    return acc;
}
