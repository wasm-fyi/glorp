const NBODY: usize = 32;

var px_init: [NBODY]i32 = undefined;
var px: [NBODY]i32 = undefined;
var py: [NBODY]i32 = undefined;
var vx: [NBODY]i32 = undefined;
var vy: [NBODY]i32 = undefined;
var mass: [NBODY]i32 = undefined;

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
    var seed: u32 = 0x6e626f64;
    var i: usize = 0;
    while (i < NBODY) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        px_init[i] = @as(i32, @intCast((seed >> 16) & 1023)) -% 512;
        seed = seed *% 1664525 +% 1013904223;
        py[i] = @as(i32, @intCast((seed >> 16) & 1023)) -% 512;
        vx[i] = @as(i32, @intCast((seed >> 24) & 15)) -% 8;
        vy[i] = @as(i32, @intCast((seed >> 20) & 15)) -% 8;
        mass[i] = 16 +% @as(i32, @intCast((seed >> 28) & 15));
    }

    @memcpy(&px, &px_init);

    var step: u32 = 0;
    while (step < 24) : (step += 1) {
        i = 0;
        while (i < NBODY) : (i += 1) {
            var ax: i32 = 0;
            var ay: i32 = 0;
            var j: usize = 0;
            while (j < NBODY) : (j += 1) {
                if (i == j) continue;
                const dx = px[j] -% px[i];
                const dy = py[j] -% py[i];
                const dist2: i32 = dx *% dx +% dy *% dy +% 256; // softening
                const dist = isqrt32(@intCast(if (dist2 > 0) dist2 else 256));
                var inv_d3_den = @divTrunc(dist2 *% dist, 256);
                if (inv_d3_den <= 0) inv_d3_den = 1;
                ax +%= @divTrunc(dx *% mass[j] *% 8, inv_d3_den);
                ay +%= @divTrunc(dy *% mass[j] *% 8, inv_d3_den);
            }
            vx[i] +%= ax;
            vy[i] +%= ay;
        }
        i = 0;
        while (i < NBODY) : (i += 1) {
            px[i] +%= vx[i] >> 2;
            py[i] +%= vy[i] >> 2;
        }
    }

    var acc: u32 = 2166136261;
    i = 0;
    while (i < NBODY) : (i += 1) {
        acc = (acc ^ @as(u32, @bitCast(px[i])) ^ @as(u32, @bitCast(py[i]))) *% 16777619;
    }
    return acc;
}
