const std = @import("std");

/// Halton low-discrepancy sequence coordinate in [0, 1).
pub fn halton(index_in: u32, base: u32) f32 {
    var f: f32 = 1.0;
    var r: f32 = 0.0;
    var i = index_in;
    const bf: f32 = @floatFromInt(base);
    while (i > 0) {
        f /= bf;
        r += f * @as(f32, @floatFromInt(i % base));
        i /= base;
    }
    return r;
}
