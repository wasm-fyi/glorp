var src_grad: [4096]i32 = undefined;
var work_buf: [4096]i32 = undefined;
var out_q: [4096]u8 = undefined;

export fn benchmark() u32 {
    var y: usize = 0;
    while (y < 64) : (y += 1) {
        var x: usize = 0;
        while (x < 64) : (x += 1) {
            const idx = y * 64 + x;
            const gx: i32 = @intCast(x * 3);
            const gy: i32 = @intCast(y * 2);
            const wave: i32 = @intCast(((x *% 11 +% y *% 7) & 31));
            src_grad[idx] = (gx +% gy +% wave) *% 16;
        }
    }

    @memcpy(&work_buf, &src_grad);

    y = 0;
    while (y < 64) : (y += 1) {
        var x: usize = 0;
        while (x < 64) : (x += 1) {
            const idx = y * 64 + x;
            var old_val = work_buf[idx];
            if (old_val < 0) old_val = 0;
            if (old_val > 4080) old_val = 4080;

            var level: u8 = 0;
            var new_val: i32 = 0;
            if (old_val >= 3400) {
                level = 3;
                new_val = 4080;
            } else if (old_val >= 2040) {
                level = 2;
                new_val = 2720;
            } else if (old_val >= 680) {
                level = 1;
                new_val = 1360;
            }
            out_q[idx] = level;

            const err = old_val -% new_val;
            if (x + 1 < 64) {
                work_buf[idx + 1] +%= @divTrunc(err *% 7, 16);
            }
            if (y + 1 < 64) {
                if (x > 0) {
                    work_buf[idx + 63] +%= @divTrunc(err *% 3, 16);
                }
                work_buf[idx + 64] +%= @divTrunc(err *% 5, 16);
                if (x + 1 < 64) {
                    work_buf[idx + 65] +%= @divTrunc(err, 16);
                }
            }
        }
    }

    var acc: u32 = 2166136261;
    var i: usize = 0;
    while (i < 4096) : (i += 1) {
        acc = (acc ^ @as(u32, out_q[i])) *% 16777619;
    }
    return acc;
}
