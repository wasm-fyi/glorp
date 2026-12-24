const NBOX: usize = 24;
const HALF: i32 = 32;
const WORLD: i32 = 1024;

var bx_init: [NBOX]i32 = undefined;
var bx: [NBOX]i32 = undefined;
var by: [NBOX]i32 = undefined;
var vx: [NBOX]i32 = undefined;
var vy: [NBOX]i32 = undefined;

fn absI32(v: i32) i32 {
    return if (v < 0) -%v else v;
}

export fn benchmark() u32 {
    var seed: u32 = 0x41414242;
    var i: usize = 0;
    while (i < NBOX) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        bx_init[i] = 80 +% @as(i32, @intCast((seed >> 16) & 767));
        seed = seed *% 1664525 +% 1013904223;
        by[i] = 80 +% @as(i32, @intCast((seed >> 16) & 767));
        vx[i] = @as(i32, @intCast((seed >> 24) & 31)) -% 16;
        vy[i] = @as(i32, @intCast((seed >> 12) & 31)) -% 16;
    }

    @memcpy(&bx, &bx_init);

    var bounces: u32 = 0;
    var step: u32 = 0;
    while (step < 96) : (step += 1) {
        i = 0;
        while (i < NBOX) : (i += 1) {
            bx[i] +%= vx[i];
            by[i] +%= vy[i];
            if (bx[i] < HALF) {
                bx[i] = HALF;
                vx[i] = -%vx[i];
                bounces +%= 1;
            } else if (bx[i] > WORLD - HALF) {
                bx[i] = WORLD - HALF;
                vx[i] = -%vx[i];
                bounces +%= 1;
            }
            if (by[i] < HALF) {
                by[i] = HALF;
                vy[i] = -%vy[i];
                bounces +%= 1;
            } else if (by[i] > WORLD - HALF) {
                by[i] = WORLD - HALF;
                vy[i] = -%vy[i];
                bounces +%= 1;
            }
        }

        // Pairwise elastic AABB collision with positional correction
        i = 0;
        while (i < NBOX) : (i += 1) {
            var j: usize = i + 1;
            while (j < NBOX) : (j += 1) {
                const dx = bx[j] -% bx[i];
                const dy = by[j] -% by[i];
                const ox = (HALF * 2) -% absI32(dx);
                const oy = (HALF * 2) -% absI32(dy);
                if (ox > 0 and oy > 0) {
                    bounces +%= 1;
                    if (ox < oy) {
                        const push = (ox >> 1) +% 1;
                        if (dx < 0) {
                            bx[i] +%= push;
                            bx[j] -%= push;
                        } else {
                            bx[i] -%= push;
                            bx[j] +%= push;
                        }
                        const tv = vx[i];
                        vx[i] = vx[j];
                        vx[j] = tv;
                    } else {
                        const push = (oy >> 1) +% 1;
                        if (dy < 0) {
                            by[i] +%= push;
                            by[j] -%= push;
                        } else {
                            by[i] -%= push;
                            by[j] +%= push;
                        }
                        const tv = vy[i];
                        vy[i] = vy[j];
                        vy[j] = tv;
                    }
                }
            }
        }
    }

    var acc: u32 = 2166136261 ^ bounces;
    i = 0;
    while (i < NBOX) : (i += 1) {
        acc = (acc ^ @as(u32, @bitCast(bx[i])) ^ @as(u32, @bitCast(by[i]))) *% 16777619;
    }
    return acc;
}
