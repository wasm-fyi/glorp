const tables = @import("tables.zig");

pub const RefSet = struct {
    // Unfiltered top[0..2*N] (where top[0] = corner (-1,-1), top[1..2*N] = (0..-1)..(2N-1,-1))
    // and left[0..2*N] (where left[0] = corner (-1,-1), left[1..2*N] = (-1,0)..(-1,2N-1))
    top: [tables.REF_LEN]u8 align(16),
    left: [tables.REF_LEN]u8 align(16),
};

// HEVC Clause 8.4.4.2.3: Reference sample adaptive smoothing filter
pub fn filterReferenceSamples(
    raw: *const RefSet,
    filtered: *RefSet,
    n: usize,
    mode: usize,
) void {
    const ref_count = 2 * n + 1;
    if (mode == 1 or n == 4) {
        @memcpy(filtered.top[0..ref_count], raw.top[0..ref_count]);
        @memcpy(filtered.left[0..ref_count], raw.left[0..ref_count]);
        return;
    }

    const log2_idx: usize = switch (n) {
        4 => 0,
        8 => 1,
        16 => 2,
        32 => 3,
        else => 0,
    };

    const dist_hor = @abs(@as(i32, @intCast(mode)) - 10);
    const dist_ver = @abs(@as(i32, @intCast(mode)) - 26);
    const min_dist: i32 = @intCast(@min(dist_hor, dist_ver));

    if (mode != 0 and min_dist <= tables.SMOOTH_THRESH[log2_idx]) {
        @memcpy(filtered.top[0..ref_count], raw.top[0..ref_count]);
        @memcpy(filtered.left[0..ref_count], raw.left[0..ref_count]);
        return;
    }

    // Check HEVC strong intra smoothing condition for 32x32 blocks
    if (n == 32) {
        const tl: i32 = raw.top[0];
        const tr: i32 = raw.top[2 * n];
        const tm: i32 = raw.top[n];
        const bl: i32 = raw.left[2 * n];
        const lm: i32 = raw.left[n];
        const cond_t = @abs(tl + tr - 2 * tm) < 8;
        const cond_l = @abs(tl + bl - 2 * lm) < 8;
        if (cond_t and cond_l) {
            filtered.top[0] = raw.top[0];
            filtered.left[0] = raw.left[0];
            filtered.top[2 * n] = raw.top[2 * n];
            filtered.left[2 * n] = raw.left[2 * n];
            for (1..2 * n) |i| {
                const ii: i32 = @intCast(i);
                const t_interp = ((64 - ii) * tl + ii * tr + 32) >> 6;
                const l_interp = ((64 - ii) * tl + ii * bl + 32) >> 6;
                filtered.top[i] = @intCast(t_interp);
                filtered.left[i] = @intCast(l_interp);
            }
            return;
        }
    }

    // Standard 3-tap [1, 2, 1] / 4 boundary smoothing
    filtered.top[0] = @intCast((@as(u16, raw.left[1]) + 2 * @as(u16, raw.top[0]) + @as(u16, raw.top[1]) + 2) >> 2);
    filtered.left[0] = filtered.top[0];

    for (1..2 * n) |i| {
        filtered.top[i] = @intCast((@as(u16, raw.top[i - 1]) + 2 * @as(u16, raw.top[i]) + @as(u16, raw.top[i + 1]) + 2) >> 2);
        filtered.left[i] = @intCast((@as(u16, raw.left[i - 1]) + 2 * @as(u16, raw.left[i]) + @as(u16, raw.left[i + 1]) + 2) >> 2);
    }
    filtered.top[2 * n] = raw.top[2 * n];
    filtered.left[2 * n] = raw.left[2 * n];
}
