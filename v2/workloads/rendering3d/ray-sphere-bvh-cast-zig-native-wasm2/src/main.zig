const NSPHERES: usize = 16;
const W: usize = 32;
const H: usize = 32;

var sx_src: [NSPHERES]i32 = undefined;
var sx: [NSPHERES]i32 = undefined;
var sy: [NSPHERES]i32 = undefined;
var sz: [NSPHERES]i32 = undefined;
var sr2: [NSPHERES]i32 = undefined;
var fb: [W * H]u8 = undefined;

fn isqrt32(n: u32) i32 {
    if (n == 0) return 0;
    var x: u32 = n;
    var y: u32 = (x + 1) >> 1;
    while (y < x) {
        x = y;
        y = (x + n / x) >> 1;
    }
    return @intCast(x);
}

export fn benchmark() u32 {
    var seed: u32 = 0x72617973;
    var s: usize = 0;
    while (s < NSPHERES) : (s += 1) {
        seed = seed *% 1664525 +% 1013904223;
        sx_src[s] = @as(i32, @intCast((seed >> 22) & 255)) -% 128;
        seed = seed *% 1664525 +% 1013904223;
        sy[s] = @as(i32, @intCast((seed >> 22) & 255)) -% 128;
        sz[s] = 160 +% @as(i32, @intCast((seed >> 24) & 127));
        const r: i32 = 24 +% @as(i32, @intCast((seed >> 27) & 31));
        sr2[s] = r *% r;
    }

    @memcpy(&sx, &sx_src);

    var py: usize = 0;
    while (py < H) : (py += 1) {
        var px: usize = 0;
        while (px < W) : (px += 1) {
            const dx: i32 = (@as(i32, @intCast(px)) -% 16) *% 8;
            const dy: i32 = (@as(i32, @intCast(py)) -% 16) *% 8;
            const dz: i32 = 128;
            const a = dx *% dx +% dy *% dy +% dz *% dz;

            var best_t: i32 = 0x7fffffff;
            var hit_s: usize = NSPHERES;

            s = 0;
            while (s < NSPHERES) : (s += 1) {
                const b = dx *% sx[s] +% dy *% sy[s] +% dz *% sz[s];
                const c = sx[s] *% sx[s] +% sy[s] *% sy[s] +% sz[s] *% sz[s] -% sr2[s];
                const disc = @divTrunc(b, 16) *% @divTrunc(b, 16) -% @divTrunc(a, 16) *% @divTrunc(c, 16);
                if (disc >= 0) {
                    const root = isqrt32(@intCast(disc)) *% 16;
                    const t_num = b -% root;
                    if (t_num > 0 and t_num < best_t) {
                        best_t = t_num;
                        hit_s = s;
                    }
                }
            }

            if (hit_s < NSPHERES) {
                const shade: i32 = 255 -% @divTrunc(best_t, 512);
                const clamped: u8 = if (shade < 16) 16 else if (shade > 255) 255 else @truncate(@as(u32, @intCast(shade)));
                fb[py * W + px] = clamped;
            } else {
                fb[py * W + px] = 0;
            }
        }
    }

    var acc: u32 = 2166136261;
    var i: usize = 0;
    while (i < W * H) : (i += 1) {
        acc = (acc ^ @as(u32, fb[i])) *% 16777619;
    }
    return acc;
}
