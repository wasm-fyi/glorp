const std = @import("std");
const gaddag = @import("gaddag.zig");

pub const SIZE: usize = 15;
pub const NUM_SQUARES: usize = SIZE * SIZE;

pub const Bonus = enum(u8) {
    none = 0,
    dl = 1,
    tl = 2,
    dw = 3,
    tw = 4,
};

/// Standard Scrabble 15x15 bonus grid
pub const BONUS_GRID: [SIZE][SIZE]Bonus = .{
    .{ .tw, .none, .none, .dl, .none, .none, .none, .tw, .none, .none, .none, .dl, .none, .none, .tw },
    .{ .none, .dw, .none, .none, .none, .tl, .none, .none, .none, .tl, .none, .none, .none, .dw, .none },
    .{ .none, .none, .dw, .none, .none, .none, .dl, .none, .dl, .none, .none, .none, .dw, .none, .none },
    .{ .dl, .none, .none, .dw, .none, .none, .none, .dl, .none, .none, .none, .dw, .none, .none, .dl },
    .{ .none, .none, .none, .none, .dw, .none, .none, .none, .none, .none, .dw, .none, .none, .none, .none },
    .{ .none, .tl, .none, .none, .none, .tl, .none, .none, .none, .tl, .none, .none, .none, .tl, .none },
    .{ .none, .none, .dl, .none, .none, .none, .dl, .none, .dl, .none, .none, .none, .dl, .none, .none },
    .{ .tw, .none, .none, .dl, .none, .none, .none, .dw, .none, .none, .none, .dl, .none, .none, .tw },
    .{ .none, .none, .dl, .none, .none, .none, .dl, .none, .dl, .none, .none, .none, .dl, .none, .none },
    .{ .none, .tl, .none, .none, .none, .tl, .none, .none, .none, .tl, .none, .none, .none, .tl, .none },
    .{ .none, .none, .none, .none, .dw, .none, .none, .none, .none, .none, .dw, .none, .none, .none, .none },
    .{ .dl, .none, .none, .dw, .none, .none, .none, .dl, .none, .none, .none, .dw, .none, .none, .dl },
    .{ .none, .none, .dw, .none, .none, .none, .dl, .none, .dl, .none, .none, .none, .dw, .none, .none },
    .{ .none, .dw, .none, .none, .none, .tl, .none, .none, .none, .tl, .none, .none, .none, .dw, .none },
    .{ .tw, .none, .none, .dl, .none, .none, .none, .tw, .none, .none, .none, .dl, .none, .none, .tw },
};

/// Official English Scrabble letter point values A..Z
pub const LETTER_POINTS = [26]u8{
    1, 3, 3, 2, 1, 4, 2, 4, 1, 8,
    5, 1, 3, 1, 1, 3, 10, 1, 1, 1,
    1, 4, 4, 8, 4, 10,
};

pub const ALL_LETTERS: u32 = (1 << 26) - 1;

pub extern "gaddag_mem" fn gaddag_upload_cross(cross_ptr: [*]const u32, count: u64) void;
pub extern "gaddag_mem" fn gaddag_rack_simd_sig(rack16_ptr: [*]const u8, weights16_ptr: [*]const i8) i32;

pub const Board = struct {
    /// -1 = empty, 0..25 = A..Z, bit 7 (0x80) set if played with a blank tile
    cells: [SIZE][SIZE]i16,
    cross_across: [SIZE][SIZE]u32,
    cross_down: [SIZE][SIZE]u32,
    cross_score_across: [SIZE][SIZE]u16,
    cross_score_down: [SIZE][SIZE]u16,
    tiles_placed: u32,

    pub fn init() Board {
        return .{
            .cells = @splat(@splat(-1)),
            .cross_across = @splat(@splat(ALL_LETTERS)),
            .cross_down = @splat(@splat(ALL_LETTERS)),
            .cross_score_across = @splat(@splat(0)),
            .cross_score_down = @splat(@splat(0)),
            .tiles_placed = 0,
        };
    }

    pub inline fn isEmpty(self: *const Board, r: usize, c: usize) bool {
        return self.cells[r][c] < 0;
    }

    pub inline fn letterAt(self: *const Board, r: usize, c: usize) u8 {
        return @intCast(self.cells[r][c] & 0x1F);
    }

    pub inline fn tileScoreAt(self: *const Board, r: usize, c: usize) u16 {
        const v = self.cells[r][c];
        if (v < 0 or (v & 0x80) != 0) return 0;
        return LETTER_POINTS[@intCast(v & 0x1F)];
    }

    pub fn placeWord(self: *Board, row: usize, col: usize, horiz: bool, letters: []const u8, blank_mask: u32) void {
        for (letters, 0..) |ch, i| {
            const r = if (horiz) row else row + i;
            const c = if (horiz) col + i else col;
            if (self.isEmpty(r, c)) {
                const is_blank: i16 = if (((blank_mask >> @intCast(i)) & 1) != 0) 0x80 else 0;
                self.cells[r][c] = @as(i16, ch) | is_blank;
                self.tiles_placed += 1;
            }
        }
    }

    fn computePerpCheck(self: *const Board, dawg: gaddag.Dawg, r: usize, c: usize, check_vert: bool) struct { mask: u32, sum: u16 } {
        var before_len: usize = 0;
        var before_buf: [15]u8 = undefined;
        var after_len: usize = 0;
        var after_buf: [15]u8 = undefined;
        var sum: u16 = 0;

        if (check_vert) {
            var rr = r;
            while (rr > 0 and !self.isEmpty(rr - 1, c)) {
                rr -= 1;
                before_buf[before_len] = self.letterAt(rr, c);
                sum += self.tileScoreAt(rr, c);
                before_len += 1;
            }
            rr = r + 1;
            while (rr < SIZE and !self.isEmpty(rr, c)) {
                after_buf[after_len] = self.letterAt(rr, c);
                sum += self.tileScoreAt(rr, c);
                after_len += 1;
                rr += 1;
            }
        } else {
            var cc = c;
            while (cc > 0 and !self.isEmpty(r, cc - 1)) {
                cc -= 1;
                before_buf[before_len] = self.letterAt(r, cc);
                sum += self.tileScoreAt(r, cc);
                before_len += 1;
            }
            cc = c + 1;
            while (cc < SIZE and !self.isEmpty(r, cc)) {
                after_buf[after_len] = self.letterAt(r, cc);
                sum += self.tileScoreAt(r, cc);
                after_len += 1;
                cc += 1;
            }
        }

        if (before_len == 0 and after_len == 0) {
            return .{ .mask = ALL_LETTERS, .sum = 0 };
        }

        // Using GADDAG: step candidate letter `ch` first, then reversed `before_buf`
        // (closest-to-square first), then if `after_len > 0` step '+' and `after_buf`.
        const base_state = dawg.root_state;

        var mask: u32 = 0;
        for (0..26) |ch| {
            var st = base_state;
            var res = gaddag.stepArc(st, @intCast(ch));
            if (!res.found) continue;
            st = res.next_state;

            var ok = true;
            if (before_len > 0) {
                for (0..before_len) |i| {
                    res = gaddag.stepArc(st, before_buf[i]);
                    if (!res.found) {
                        ok = false;
                        break;
                    }
                    st = res.next_state;
                }
                if (!ok) continue;
            }

            if (after_len == 0) {
                if (res.is_terminal) mask |= (@as(u32, 1) << @intCast(ch));
            } else {
                res = gaddag.stepArc(st, gaddag.SEP);
                if (!res.found) continue;
                st = res.next_state;
                for (0..after_len) |i| {
                    res = gaddag.stepArc(st, after_buf[i]);
                    if (!res.found) {
                        ok = false;
                        break;
                    }
                    st = res.next_state;
                }
                if (ok and res.is_terminal) {
                    mask |= (@as(u32, 1) << @intCast(ch));
                }
            }
        }

        return .{ .mask = mask, .sum = sum };
    }

    pub fn recomputeCrossChecks(self: *Board, dawg: gaddag.Dawg) void {
        var flat_cross: [2 * NUM_SQUARES]u32 = undefined;
        for (0..SIZE) |r| {
            for (0..SIZE) |c| {
                if (!self.isEmpty(r, c)) {
                    self.cross_across[r][c] = 0;
                    self.cross_down[r][c] = 0;
                    self.cross_score_across[r][c] = 0;
                    self.cross_score_down[r][c] = 0;
                } else {
                    const ca = self.computePerpCheck(dawg, r, c, true);
                    const cd = self.computePerpCheck(dawg, r, c, false);
                    self.cross_across[r][c] = ca.mask;
                    self.cross_score_across[r][c] = ca.sum;
                    self.cross_down[r][c] = cd.mask;
                    self.cross_score_down[r][c] = cd.sum;
                }
                flat_cross[r * SIZE + c] = self.cross_across[r][c];
                flat_cross[NUM_SQUARES + r * SIZE + c] = self.cross_down[r][c];
            }
        }
        gaddag_upload_cross(&flat_cross, 2 * NUM_SQUARES);
    }
};
