const tables = @import("tables.zig");
const rf = @import("ref_filter.zig");

fn predictPlanar(refs: *const rf.RefSet, dst: []u8, n: usize) void {
    const log2_n: u5 = switch (n) {
        4 => 2,
        8 => 3,
        16 => 4,
        32 => 5,
        else => 2,
    };
    const shift: u5 = log2_n + 1;
    const tr: i32 = refs.top[n + 1];
    const bl: i32 = refs.left[n + 1];
    const ni: i32 = @intCast(n);

    for (0..n) |y| {
        const yi: i32 = @intCast(y);
        const ly: i32 = refs.left[1 + y];
        for (0..n) |x| {
            const xi: i32 = @intCast(x);
            const tx: i32 = refs.top[1 + x];
            const h_pred = (ni - 1 - xi) * ly + (xi + 1) * tr;
            const v_pred = (ni - 1 - yi) * tx + (yi + 1) * bl;
            dst[y * n + x] = @intCast((h_pred + v_pred + ni) >> shift);
        }
    }
}

fn predictDC(refs: *const rf.RefSet, dst: []u8, n: usize) void {
    const log2_n: u5 = switch (n) {
        4 => 2,
        8 => 3,
        16 => 4,
        32 => 5,
        else => 2,
    };
    var sum: u32 = 0;
    for (1..n + 1) |i| {
        sum += refs.top[i];
        sum += refs.left[i];
    }
    const dc: u8 = @intCast((sum + @as(u32, @intCast(n))) >> (log2_n + 1));

    const vdc: @Vector(16, u8) = @splat(dc);
    const total = n * n;
    var i: usize = 0;
    while (i + 16 <= total) : (i += 16) {
        dst[i..][0..16].* = vdc;
    }

    // HEVC Clause 8.4.4.2.5: boundary filter on top row and left column for N < 32
    if (n < 32) {
        const dc3: u16 = 3 * @as(u16, dc) + 2;
        dst[0] = @intCast((@as(u16, refs.top[1]) + 2 * @as(u16, dc) + @as(u16, refs.left[1]) + 2) >> 2);
        for (1..n) |x| {
            dst[x] = @intCast((@as(u16, refs.top[1 + x]) + dc3) >> 2);
        }
        for (1..n) |y| {
            dst[y * n] = @intCast((@as(u16, refs.left[1 + y]) + dc3) >> 2);
        }
    }
}

fn predictAngular(refs: *const rf.RefSet, dst: []u8, n: usize, mode: usize) void {
    const is_vertical = mode >= 18;
    const angle = tables.INTRA_PRED_ANGLE[mode];
    const inv_angle = tables.INV_ANGLE[mode];

    // Build main reference array ref_main[0 .. 3*MAX_BLK] anchored at offset N
    var ref_buf: [tables.MAX_BLK * 3 + 2]u8 align(16) = undefined;
    const anchor = n;

    if (is_vertical) {
        for (0..n + 1) |k| {
            ref_buf[anchor + k] = refs.top[k];
        }
        if (angle < 0) {
            const min_k: i32 = (@as(i32, @intCast(n)) * angle) >> 5;
            if (min_k < -1) {
                var k: i32 = -1;
                while (k >= min_k) : (k -= 1) {
                    const side_idx: usize = @intCast(((-k) * inv_angle + 128) >> 8);
                    const dst_idx: usize = @intCast(@as(i32, @intCast(anchor)) + k);
                    ref_buf[dst_idx] = refs.left[side_idx];
                }
            }
        } else {
            for (n + 1..2 * n + 1) |k| {
                ref_buf[anchor + k] = refs.top[k];
            }
        }
    } else {
        for (0..n + 1) |k| {
            ref_buf[anchor + k] = refs.left[k];
        }
        if (angle < 0) {
            const min_k: i32 = (@as(i32, @intCast(n)) * angle) >> 5;
            if (min_k < -1) {
                var k: i32 = -1;
                while (k >= min_k) : (k -= 1) {
                    const side_idx: usize = @intCast(((-k) * inv_angle + 128) >> 8);
                    const dst_idx: usize = @intCast(@as(i32, @intCast(anchor)) + k);
                    ref_buf[dst_idx] = refs.top[side_idx];
                }
            }
        } else {
            for (n + 1..2 * n + 1) |k| {
                ref_buf[anchor + k] = refs.left[k];
            }
        }
    }

    // Generate predicted pixels using 1/32-pel bilinear interpolation
    // For vertical modes, each row y shares the exact same (iIdx, iFact) -> SIMD128 along x!
    if (is_vertical) {
        const v32: @Vector(8, i16) = @splat(32);
        const v16: @Vector(8, i16) = @splat(16);
        for (0..n) |y| {
            const delta_pos: i32 = @as(i32, @intCast(y + 1)) * angle;
            const delta_idx: i32 = delta_pos >> 5;
            const i_fact: i16 = @intCast(delta_pos & 31);
            const base_idx: usize = @intCast(@as(i32, @intCast(anchor + 1)) + delta_idx);

            if (i_fact == 0) {
                @memcpy(dst[y * n .. y * n + n], ref_buf[base_idx .. base_idx + n]);
            } else if (n >= 8) {
                const vf: @Vector(8, i16) = @splat(i_fact);
                const w0 = v32 - vf;
                var x: usize = 0;
                while (x < n) : (x += 8) {
                    const a8: @Vector(8, u8) = ref_buf[base_idx + x ..][0..8].*;
                    const b8: @Vector(8, u8) = ref_buf[base_idx + x + 1 ..][0..8].*;
                    const a16: @Vector(8, i16) = @intCast(a8);
                    const b16: @Vector(8, i16) = @intCast(b8);
                    const interp = (w0 * a16 + vf * b16 + v16) >> @as(@Vector(8, u4), @splat(5));
                    const out8: @Vector(8, u8) = @intCast(interp);
                    dst[y * n + x ..][0..8].* = out8;
                }
            } else {
                const w0: i16 = 32 - i_fact;
                for (0..n) |x| {
                    const a: i16 = ref_buf[base_idx + x];
                    const b: i16 = ref_buf[base_idx + x + 1];
                    dst[y * n + x] = @intCast((w0 * a + i_fact * b + 16) >> 5);
                }
            }
        }
        // Mode 26 vertical boundary gradient post-filter for N < 32
        if (mode == 26 and n < 32) {
            const top0: i32 = refs.top[1];
            const tl: i32 = refs.top[0];
            for (0..n) |y| {
                const val = top0 + ((@as(i32, refs.left[1 + y]) - tl) >> 1);
                dst[y * n] = tables.clipU8(val);
            }
        }
    } else {
        // Horizontal-like modes (2..17): transpose indexing (x along angle, y along main)
        for (0..n) |x| {
            const delta_pos: i32 = @as(i32, @intCast(x + 1)) * angle;
            const delta_idx: i32 = delta_pos >> 5;
            const i_fact: i32 = delta_pos & 31;
            const base_idx: usize = @intCast(@as(i32, @intCast(anchor + 1)) + delta_idx);

            if (i_fact == 0) {
                for (0..n) |y| {
                    dst[y * n + x] = ref_buf[base_idx + y];
                }
            } else {
                const w0 = 32 - i_fact;
                for (0..n) |y| {
                    const a: i32 = ref_buf[base_idx + y];
                    const b: i32 = ref_buf[base_idx + y + 1];
                    dst[y * n + x] = @intCast((w0 * a + i_fact * b + 16) >> 5);
                }
            }
        }
        // Mode 10 horizontal boundary gradient post-filter for N < 32
        if (mode == 10 and n < 32) {
            const left0: i32 = refs.left[1];
            const tl: i32 = refs.left[0];
            for (0..n) |x| {
                const val = left0 + ((@as(i32, refs.top[1 + x]) - tl) >> 1);
                dst[x] = tables.clipU8(val);
            }
        }
    }
}

pub fn predictIntraBlock(
    raw_refs: *const rf.RefSet,
    dst: []u8,
    n: usize,
    mode: usize,
) void {
    var filt_refs: rf.RefSet = undefined;
    rf.filterReferenceSamples(raw_refs, &filt_refs, n, mode);

    if (mode == 0) {
        predictPlanar(&filt_refs, dst, n);
    } else if (mode == 1) {
        predictDC(&filt_refs, dst, n);
    } else {
        predictAngular(&filt_refs, dst, n, mode);
    }
}

pub fn computeBlockSAD(a: []const u8, b: []const u8, len: usize) u32 {
    var total: u32 = 0;
    var i: usize = 0;
    while (i + 16 <= len) : (i += 16) {
        const va: @Vector(16, u8) = a[i..][0..16].*;
        const vb: @Vector(16, u8) = b[i..][0..16].*;
        const mx = @max(va, vb);
        const mn = @min(va, vb);
        const diff16: @Vector(16, u16) = @intCast(mx - mn);
        total += @reduce(.Add, diff16);
    }
    while (i < len) : (i += 1) {
        const d: i32 = @as(i32, a[i]) - @as(i32, b[i]);
        total += @abs(d);
    }
    return total;
}

pub const ModeDecision = struct {
    best_mode: u8,
    best_sad: u32,
};

pub fn selectBestIntraMode(
    raw_refs: *const rf.RefSet,
    target: []const u8,
    best_pred: []u8,
    scratch_pred: []u8,
    n: usize,
) ModeDecision {
    const area = n * n;
    var best_mode: u8 = 0;
    var best_sad: u32 = 0xFFFFFFFF;

    for (0..tables.NUM_MODES) |mode| {
        predictIntraBlock(raw_refs, scratch_pred[0..area], n, mode);
        const sad = computeBlockSAD(target[0..area], scratch_pred[0..area], area);
        if (sad < best_sad) {
            best_sad = sad;
            best_mode = @intCast(mode);
            @memcpy(best_pred[0..area], scratch_pred[0..area]);
        }
    }
    return .{ .best_mode = best_mode, .best_sad = best_sad };
}
