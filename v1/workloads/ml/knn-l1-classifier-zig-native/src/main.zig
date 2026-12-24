const NTRAIN: usize = 160;
const NQUERY: usize = 48;
const DIM: usize = 6;
const KTOP: usize = 5;

var train_raw: [NTRAIN * DIM]i32 = undefined;
var train_x: [NTRAIN * DIM]i32 = undefined;
var train_y: [NTRAIN]u8 = undefined;
var query_x: [NQUERY * DIM]i32 = undefined;

fn absI32(v: i32) i32 {
    return if (v < 0) -%v else v;
}

export fn benchmark() u32 {
    var seed: u32 = 0x22334455;
    var i: usize = 0;
    while (i < NTRAIN) : (i += 1) {
        const cls: u8 = @truncate(i & 3);
        train_y[i] = cls;
        var d: usize = 0;
        while (d < DIM) : (d += 1) {
            seed = seed *% 1664525 +% 1013904223;
            const noise: i32 = @as(i32, @intCast((seed >> 24) & 63)) -% 32;
            train_raw[i * DIM + d] = @as(i32, cls) *% 40 +% noise;
        }
    }
    @memcpy(&train_x, &train_raw);

    i = 0;
    while (i < NQUERY * DIM) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        query_x[i] = @as(i32, @intCast((seed >> 23) & 255)) -% 32;
    }

    var acc: u32 = 2166136261;
    var q: usize = 0;
    while (q < NQUERY) : (q += 1) {
        var best_d: [KTOP]i32 = .{ 0x7fffffff, 0x7fffffff, 0x7fffffff, 0x7fffffff, 0x7fffffff };
        var best_c: [KTOP]u8 = .{ 0, 0, 0, 0, 0 };

        var t: usize = 0;
        while (t < NTRAIN) : (t += 1) {
            var dist: i32 = 0;
            var d: usize = 0;
            while (d < DIM) : (d += 1) {
                dist +%= absI32(query_x[q * DIM + d] -% train_x[t * DIM + d]);
            }
            if (dist < best_d[KTOP - 1]) {
                var pos: usize = KTOP - 1;
                while (pos > 0 and dist < best_d[pos - 1]) : (pos -= 1) {
                    best_d[pos] = best_d[pos - 1];
                    best_c[pos] = best_c[pos - 1];
                }
                best_d[pos] = dist;
                best_c[pos] = train_y[t];
            }
        }

        var votes: [4]u32 = .{ 0, 0, 0, 0 };
        var k: usize = 0;
        while (k < KTOP) : (k += 1) {
            votes[best_c[k]] +%= 1;
        }
        var win: u32 = 0;
        var win_v: u32 = votes[0];
        var c: usize = 1;
        while (c < 4) : (c += 1) {
            if (votes[c] > win_v) {
                win_v = votes[c];
                win = @intCast(c);
            }
        }
        acc = (acc ^ win ^ @as(u32, @bitCast(best_d[0]))) *% 16777619;
    }
    return acc;
}
