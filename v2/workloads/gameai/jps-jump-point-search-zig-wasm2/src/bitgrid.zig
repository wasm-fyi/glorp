const std = @import("std");

pub const GRID_W: usize = 128;
pub const GRID_H: usize = 128;
pub const WORDS_PER_ROW: usize = GRID_W / 64; // 2 u64 words per row
pub const WORDS_PER_COL: usize = GRID_H / 64; // 2 u64 words per col

/// Bit-packed 2D walkable grid with both row-major and transposed column-major u64 bitsets
/// for 64-cell-at-a-time JPS cardinal jump & forced-neighbor bit scanning.
/// Bit = 1 means walkable; Bit = 0 means blocked.
pub const BitGrid = struct {
    rows: [GRID_H][WORDS_PER_ROW]u64,
    cols: [GRID_W][WORDS_PER_COL]u64,

    pub fn initAllOpen() BitGrid {
        var g: BitGrid = undefined;
        for (0..GRID_H) |y| {
            g.rows[y] = .{ ~@as(u64, 0), ~@as(u64, 0) };
        }
        for (0..GRID_W) |x| {
            g.cols[x] = .{ ~@as(u64, 0), ~@as(u64, 0) };
        }
        return g;
    }

    pub fn setBlocked(self: *BitGrid, x: i32, y: i32) void {
        if (x < 0 or y < 0 or x >= GRID_W or y >= GRID_H) return;
        const ux: usize = @intCast(x);
        const uy: usize = @intCast(y);
        self.rows[uy][ux >> 6] &= ~(@as(u64, 1) << @intCast(ux & 63));
        self.cols[ux][uy >> 6] &= ~(@as(u64, 1) << @intCast(uy & 63));
    }

    pub fn setOpen(self: *BitGrid, x: i32, y: i32) void {
        if (x < 0 or y < 0 or x >= GRID_W or y >= GRID_H) return;
        const ux: usize = @intCast(x);
        const uy: usize = @intCast(y);
        self.rows[uy][ux >> 6] |= (@as(u64, 1) << @intCast(ux & 63));
        self.cols[ux][uy >> 6] |= (@as(u64, 1) << @intCast(uy & 63));
    }

    pub inline fn isWalkable(self: *const BitGrid, x: i32, y: i32) bool {
        if (x < 0 or y < 0 or x >= GRID_W or y >= GRID_H) return false;
        const ux: usize = @intCast(x);
        const uy: usize = @intCast(y);
        return ((self.rows[uy][ux >> 6] >> @intCast(ux & 63)) & 1) != 0;
    }

    /// Bit-scanned horizontal jump from `(x, y)` in direction `dx` (+1 or -1).
    /// Returns jump point x coordinate, or -1 if blocked before any jump point or goal.
    pub fn jumpHorizontal(self: *const BitGrid, x0: i32, y: i32, dx: i32, gx: i32, gy: i32) i32 {
        if (y < 0 or y >= GRID_H) return -1;
        const uy: usize = @intCast(y);
        const row = &self.rows[uy];
        const has_above = uy > 0;
        const has_below = uy + 1 < GRID_H;

        var x = x0 + dx;
        if (dx > 0) {
            while (x < GRID_W) {
                const ux: usize = @intCast(x);
                const w: usize = ux >> 6;
                const bit: u6 = @intCast(ux & 63);
                const mask_ge = (~@as(u64, 0)) << bit;

                const cur_word = row[w];
                const blocked_bits = (~cur_word) & mask_ge;

                const above_cur: u64 = if (has_above) self.rows[uy - 1][w] else 0;
                const above_next_b0: u64 = if (has_above and w + 1 < WORDS_PER_ROW) (self.rows[uy - 1][w + 1] & 1) else 0;
                const above_shr1 = (above_cur >> 1) | (above_next_b0 << 63);

                const below_cur: u64 = if (has_below) self.rows[uy + 1][w] else 0;
                const below_next_b0: u64 = if (has_below and w + 1 < WORDS_PER_ROW) (self.rows[uy + 1][w + 1] & 1) else 0;
                const below_shr1 = (below_cur >> 1) | (below_next_b0 << 63);

                // Forced neighbor at nx if (nx, y) is open AND ((nx, y-1) blocked & (nx+1, y-1) open OR below).
                var forced = cur_word & (((~above_cur) & above_shr1) | ((~below_cur) & below_shr1)) & mask_ge;
                if (y == gy and gx >= @as(i32, @intCast(w << 6)) and gx < @as(i32, @intCast((w + 1) << 6))) {
                    const gbit: u6 = @intCast(@as(usize, @intCast(gx)) & 63);
                    if (gx >= x) {
                        forced |= cur_word & (@as(u64, 1) << gbit);
                    }
                }

                // A wall before or at a forced bit stops the scan.
                const stop_wall_x: i32 = if (blocked_bits != 0)
                    @intCast((w << 6) + @ctz(blocked_bits))
                else
                    GRID_W;
                const stop_forced_x: i32 = if (forced != 0)
                    @intCast((w << 6) + @ctz(forced))
                else
                    GRID_W;

                if (stop_forced_x < stop_wall_x) {
                    return stop_forced_x;
                }
                if (blocked_bits != 0) {
                    return -1;
                }
                x = @intCast((w + 1) << 6);
            }
            return -1;
        } else {
            while (x >= 0) {
                const ux: usize = @intCast(x);
                const w: usize = ux >> 6;
                const bit: u6 = @intCast(ux & 63);
                const mask_le = (~@as(u64, 0)) >> (63 - bit);

                const cur_word = row[w];
                const blocked_bits = (~cur_word) & mask_le;

                const above_cur: u64 = if (has_above) self.rows[uy - 1][w] else 0;
                const above_prev_b63: u64 = if (has_above and w > 0) (self.rows[uy - 1][w - 1] >> 63) else 0;
                const above_shl1 = (above_cur << 1) | above_prev_b63;

                const below_cur: u64 = if (has_below) self.rows[uy + 1][w] else 0;
                const below_prev_b63: u64 = if (has_below and w > 0) (self.rows[uy + 1][w - 1] >> 63) else 0;
                const below_shl1 = (below_cur << 1) | below_prev_b63;

                var forced = cur_word & (((~above_cur) & above_shl1) | ((~below_cur) & below_shl1)) & mask_le;
                if (y == gy and gx >= @as(i32, @intCast(w << 6)) and gx < @as(i32, @intCast((w + 1) << 6))) {
                    const gbit: u6 = @intCast(@as(usize, @intCast(gx)) & 63);
                    if (gx <= x) {
                        forced |= cur_word & (@as(u64, 1) << gbit);
                    }
                }

                const stop_wall_x: i32 = if (blocked_bits != 0)
                    @as(i32, @intCast((w << 6) + (63 - @clz(blocked_bits))))
                else
                    -1;
                const stop_forced_x: i32 = if (forced != 0)
                    @as(i32, @intCast((w << 6) + (63 - @clz(forced))))
                else
                    -1;

                if (stop_forced_x > stop_wall_x) {
                    return stop_forced_x;
                }
                if (blocked_bits != 0) {
                    return -1;
                }
                if (w == 0) break;
                x = @as(i32, @intCast(w << 6)) - 1;
            }
            return -1;
        }
    }

    /// Bit-scanned vertical jump from `(x, y)` in direction `dy` (+1 or -1) using transposed columns.
    pub fn jumpVertical(self: *const BitGrid, x: i32, y0: i32, dy: i32, gx: i32, gy: i32) i32 {
        if (x < 0 or x >= GRID_W) return -1;
        const ux: usize = @intCast(x);
        const col = &self.cols[ux];
        const has_left = ux > 0;
        const has_right = ux + 1 < GRID_W;

        var y = y0 + dy;
        if (dy > 0) {
            while (y < GRID_H) {
                const uy: usize = @intCast(y);
                const w: usize = uy >> 6;
                const bit: u6 = @intCast(uy & 63);
                const mask_ge = (~@as(u64, 0)) << bit;

                const cur_word = col[w];
                const blocked_bits = (~cur_word) & mask_ge;

                const left_cur: u64 = if (has_left) self.cols[ux - 1][w] else 0;
                const left_next_b0: u64 = if (has_left and w + 1 < WORDS_PER_COL) (self.cols[ux - 1][w + 1] & 1) else 0;
                const left_shr1 = (left_cur >> 1) | (left_next_b0 << 63);

                const right_cur: u64 = if (has_right) self.cols[ux + 1][w] else 0;
                const right_next_b0: u64 = if (has_right and w + 1 < WORDS_PER_COL) (self.cols[ux + 1][w + 1] & 1) else 0;
                const right_shr1 = (right_cur >> 1) | (right_next_b0 << 63);

                var forced = cur_word & (((~left_cur) & left_shr1) | ((~right_cur) & right_shr1)) & mask_ge;
                if (x == gx and gy >= @as(i32, @intCast(w << 6)) and gy < @as(i32, @intCast((w + 1) << 6))) {
                    const gbit: u6 = @intCast(@as(usize, @intCast(gy)) & 63);
                    if (gy >= y) {
                        forced |= cur_word & (@as(u64, 1) << gbit);
                    }
                }

                const stop_wall_y: i32 = if (blocked_bits != 0)
                    @intCast((w << 6) + @ctz(blocked_bits))
                else
                    GRID_H;
                const stop_forced_y: i32 = if (forced != 0)
                    @intCast((w << 6) + @ctz(forced))
                else
                    GRID_H;

                if (stop_forced_y < stop_wall_y) {
                    return stop_forced_y;
                }
                if (blocked_bits != 0) {
                    return -1;
                }
                y = @intCast((w + 1) << 6);
            }
            return -1;
        } else {
            while (y >= 0) {
                const uy: usize = @intCast(y);
                const w: usize = uy >> 6;
                const bit: u6 = @intCast(uy & 63);
                const mask_le = (~@as(u64, 0)) >> (63 - bit);

                const cur_word = col[w];
                const blocked_bits = (~cur_word) & mask_le;

                const left_cur: u64 = if (has_left) self.cols[ux - 1][w] else 0;
                const left_prev_b63: u64 = if (has_left and w > 0) (self.cols[ux - 1][w - 1] >> 63) else 0;
                const left_shl1 = (left_cur << 1) | left_prev_b63;

                const right_cur: u64 = if (has_right) self.cols[ux + 1][w] else 0;
                const right_prev_b63: u64 = if (has_right and w > 0) (self.cols[ux + 1][w - 1] >> 63) else 0;
                const right_shl1 = (right_cur << 1) | right_prev_b63;

                var forced = cur_word & (((~left_cur) & left_shl1) | ((~right_cur) & right_shl1)) & mask_le;
                if (x == gx and gy >= @as(i32, @intCast(w << 6)) and gy < @as(i32, @intCast((w + 1) << 6))) {
                    const gbit: u6 = @intCast(@as(usize, @intCast(gy)) & 63);
                    if (gy <= y) {
                        forced |= cur_word & (@as(u64, 1) << gbit);
                    }
                }

                const stop_wall_y: i32 = if (blocked_bits != 0)
                    @as(i32, @intCast((w << 6) + (63 - @clz(blocked_bits))))
                else
                    -1;
                const stop_forced_y: i32 = if (forced != 0)
                    @as(i32, @intCast((w << 6) + (63 - @clz(forced))))
                else
                    -1;

                if (stop_forced_y > stop_wall_y) {
                    return stop_forced_y;
                }
                if (blocked_bits != 0) {
                    return -1;
                }
                if (w == 0) break;
                y = @as(i32, @intCast(w << 6)) - 1;
            }
            return -1;
        }
    }
};
