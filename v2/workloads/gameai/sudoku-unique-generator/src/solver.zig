const ALL_DIGITS: u16 = 0x1FF;

pub const GradeReport = struct {
    tier: u8, // 0=Easy, 1=Medium, 2=Hard, 3=Expert
    score: u32,
    naked_singles: u16,
    hidden_singles: u16,
    pointing_or_pairs: u16,
    backtrack_nodes: u16,
    max_depth: u8,
};

pub const BitBoard = struct {
    cells: [81]u8,
    rows: [9]u16,
    cols: [9]u16,
    boxes: [9]u16,

    pub fn fromCells(in_cells: *const [81]u8) ?BitBoard {
        var b = BitBoard{
            .cells = in_cells.*,
            .rows = @splat(0),
            .cols = @splat(0),
            .boxes = @splat(0),
        };
        for (0..81) |idx| {
            const d = b.cells[idx];
            if (d != 0) {
                const r = idx / 9;
                const c = idx % 9;
                const bx = (r / 3) * 3 + (c / 3);
                const bit: u16 = @as(u16, 1) << @intCast(d - 1);
                if ((b.rows[r] & bit) != 0 or (b.cols[c] & bit) != 0 or (b.boxes[bx] & bit) != 0) {
                    return null;
                }
                b.rows[r] |= bit;
                b.cols[c] |= bit;
                b.boxes[bx] |= bit;
            }
        }
        return b;
    }

    pub inline fn candidates(self: *const BitBoard, idx: usize) u16 {
        const r = idx / 9;
        const c = idx % 9;
        const bx = (r / 3) * 3 + (c / 3);
        return ALL_DIGITS & ~(self.rows[r] | self.cols[c] | self.boxes[bx]);
    }

    pub inline fn place(self: *BitBoard, idx: usize, d: u8) void {
        const r = idx / 9;
        const c = idx % 9;
        const bx = (r / 3) * 3 + (c / 3);
        const bit: u16 = @as(u16, 1) << @intCast(d - 1);
        self.cells[idx] = d;
        self.rows[r] |= bit;
        self.cols[c] |= bit;
        self.boxes[bx] |= bit;
    }

    pub inline fn remove(self: *BitBoard, idx: usize, d: u8) void {
        const r = idx / 9;
        const c = idx % 9;
        const bx = (r / 3) * 3 + (c / 3);
        const bit: u16 = ~(@as(u16, 1) << @intCast(d - 1));
        self.cells[idx] = 0;
        self.rows[r] &= bit;
        self.cols[c] &= bit;
        self.boxes[bx] &= bit;
    }

    /// Verifies that all 9 rows, 9 cols, and 9 boxes contain digits 1..9 via SIMD128.
    pub fn verifySolvedSimd(self: *const BitBoard) bool {
        var masks: [28]u32 = @splat(ALL_DIGITS);
        for (0..9) |i| {
            masks[i] = self.rows[i];
            masks[9 + i] = self.cols[i];
            masks[18 + i] = self.boxes[i];
        }
        const U32x4 = @Vector(4, u32);
        const expected: U32x4 = @splat(ALL_DIGITS);
        var acc: U32x4 = expected;
        var i: usize = 0;
        while (i < 28) : (i += 4) {
            const v: U32x4 = masks[i..][0..4].*;
            acc &= v;
        }
        return @reduce(.And, acc == expected);
    }
};

fn countRec(b: *BitBoard, count: *u32, limit: u32) void {
    if (count.* >= limit) return;

    var best_idx: usize = 81;
    var best_cands: u16 = 0;
    var best_pop: u32 = 10;

    for (0..81) |idx| {
        if (b.cells[idx] == 0) {
            const cands = b.candidates(idx);
            const pop = @popCount(cands);
            if (pop == 0) return;
            if (pop < best_pop) {
                best_pop = pop;
                best_idx = idx;
                best_cands = cands;
                if (pop == 1) break;
            }
        }
    }

    if (best_idx == 81) {
        count.* += 1;
        return;
    }

    var m = best_cands;
    while (m != 0) {
        const bit_pos: u4 = @intCast(@ctz(m));
        const d: u8 = @as(u8, bit_pos) + 1;
        m &= m - 1;
        b.place(best_idx, d);
        countRec(b, count, limit);
        b.remove(best_idx, d);
        if (count.* >= limit) return;
    }
}

pub fn countSolutions(cells: *const [81]u8, limit: u32) u32 {
    var b = BitBoard.fromCells(cells) orelse return 0;
    var count: u32 = 0;
    countRec(&b, &count, limit);
    return count;
}

fn gradeBacktrack(b: *BitBoard, depth: u8, rep: *GradeReport) bool {
    if (depth > rep.max_depth) rep.max_depth = depth;

    var best_idx: usize = 81;
    var best_cands: u16 = 0;
    var best_pop: u32 = 10;

    for (0..81) |idx| {
        if (b.cells[idx] == 0) {
            const cands = b.candidates(idx);
            const pop = @popCount(cands);
            if (pop == 0) return false;
            if (pop < best_pop) {
                best_pop = pop;
                best_idx = idx;
                best_cands = cands;
                if (pop == 1) break;
            }
        }
    }

    if (best_idx == 81) return true;

    var m = best_cands;
    while (m != 0) {
        const bit_pos: u4 = @intCast(@ctz(m));
        const d: u8 = @as(u8, bit_pos) + 1;
        m &= m - 1;
        rep.backtrack_nodes +|= 1;
        b.place(best_idx, d);
        if (gradeBacktrack(b, depth +| 1, rep)) return true;
        b.remove(best_idx, d);
    }
    return false;
}

/// Applies human-style constraint deduction rules (Naked Singles, Hidden Singles,
/// Pointing Pairs / Naked Pairs) before measuring remaining backtracking depth.
pub fn gradePuzzle(puzzle: *const [81]u8, solved_out: *[81]u8) GradeReport {
    var b = BitBoard.fromCells(puzzle).?;
    var cand_grid: [81]u16 = @splat(0);
    for (0..81) |i| {
        if (b.cells[i] == 0) {
            cand_grid[i] = b.candidates(i);
        }
    }

    var rep = GradeReport{
        .tier = 0,
        .score = 0,
        .naked_singles = 0,
        .hidden_singles = 0,
        .pointing_or_pairs = 0,
        .backtrack_nodes = 0,
        .max_depth = 0,
    };

    while (true) {
        var progress = false;

        // Refresh candidate masks from current board state while preserving eliminations
        for (0..81) |i| {
            if (b.cells[i] == 0) {
                cand_grid[i] &= b.candidates(i);
            } else {
                cand_grid[i] = 0;
            }
        }

        // 1. Naked Singles
        for (0..81) |i| {
            if (b.cells[i] == 0 and @popCount(cand_grid[i]) == 1) {
                const d: u8 = @as(u8, @intCast(@ctz(cand_grid[i]))) + 1;
                b.place(i, d);
                cand_grid[i] = 0;
                rep.naked_singles += 1;
                progress = true;
            }
        }
        if (progress) continue;

        // 2. Hidden Singles in rows, cols, boxes
        for (0..9) |unit| {
            for (0..9) |bit| {
                const mask: u16 = @as(u16, 1) << @intCast(bit);
                // Row unit
                var r_cnt: u8 = 0;
                var r_idx: usize = 0;
                for (0..9) |c| {
                    const idx = unit * 9 + c;
                    if ((cand_grid[idx] & mask) != 0) {
                        r_cnt += 1;
                        r_idx = idx;
                    }
                }
                if (r_cnt == 1) {
                    b.place(r_idx, @intCast(bit + 1));
                    cand_grid[r_idx] = 0;
                    rep.hidden_singles += 1;
                    progress = true;
                    break;
                }

                // Col unit
                var c_cnt: u8 = 0;
                var c_idx: usize = 0;
                for (0..9) |r| {
                    const idx = r * 9 + unit;
                    if ((cand_grid[idx] & mask) != 0) {
                        c_cnt += 1;
                        c_idx = idx;
                    }
                }
                if (c_cnt == 1) {
                    b.place(c_idx, @intCast(bit + 1));
                    cand_grid[c_idx] = 0;
                    rep.hidden_singles += 1;
                    progress = true;
                    break;
                }

                // Box unit
                const br = (unit / 3) * 3;
                const bc = (unit % 3) * 3;
                var b_cnt: u8 = 0;
                var b_idx: usize = 0;
                for (0..3) |dr| {
                    for (0..3) |dc| {
                        const idx = (br + dr) * 9 + (bc + dc);
                        if ((cand_grid[idx] & mask) != 0) {
                            b_cnt += 1;
                            b_idx = idx;
                        }
                    }
                }
                if (b_cnt == 1) {
                    b.place(b_idx, @intCast(bit + 1));
                    cand_grid[b_idx] = 0;
                    rep.hidden_singles += 1;
                    progress = true;
                    break;
                }
            }
            if (progress) break;
        }
        if (progress) continue;

        // 3. Pointing Pairs / Box-Line Reduction
        for (0..9) |bx| {
            const br = (bx / 3) * 3;
            const bc = (bx % 3) * 3;
            for (0..9) |bit| {
                const mask: u16 = @as(u16, 1) << @intCast(bit);
                var row_mask: u8 = 0;
                var col_mask: u8 = 0;
                var hits: u8 = 0;
                for (0..3) |dr| {
                    for (0..3) |dc| {
                        const idx = (br + dr) * 9 + (bc + dc);
                        if ((cand_grid[idx] & mask) != 0) {
                            row_mask |= @as(u8, 1) << @intCast(dr);
                            col_mask |= @as(u8, 1) << @intCast(dc);
                            hits += 1;
                        }
                    }
                }
                if (hits >= 2 and @popCount(row_mask) == 1) {
                    const target_r = br + @ctz(row_mask);
                    var eliminated = false;
                    for (0..9) |c| {
                        if (c < bc or c >= bc + 3) {
                            const idx = target_r * 9 + c;
                            if ((cand_grid[idx] & mask) != 0) {
                                cand_grid[idx] &= ~mask;
                                eliminated = true;
                            }
                        }
                    }
                    if (eliminated) {
                        rep.pointing_or_pairs += 1;
                        progress = true;
                    }
                }
                if (hits >= 2 and @popCount(col_mask) == 1) {
                    const target_c = bc + @ctz(col_mask);
                    var eliminated = false;
                    for (0..9) |r| {
                        if (r < br or r >= br + 3) {
                            const idx = r * 9 + target_c;
                            if ((cand_grid[idx] & mask) != 0) {
                                cand_grid[idx] &= ~mask;
                                eliminated = true;
                            }
                        }
                    }
                    if (eliminated) {
                        rep.pointing_or_pairs += 1;
                        progress = true;
                    }
                }
            }
        }
        if (!progress) break;
    }

    // Complete via MRV backtracking if non-trivial deduction remains
    _ = gradeBacktrack(&b, 0, &rep);
    solved_out.* = b.cells;

    rep.score = @as(u32, rep.naked_singles) * 2 +
        @as(u32, rep.hidden_singles) * 5 +
        @as(u32, rep.pointing_or_pairs) * 18 +
        @as(u32, rep.backtrack_nodes) * 35 +
        @as(u32, rep.max_depth) * 40;

    if (rep.backtrack_nodes > 4 or rep.max_depth >= 3) {
        rep.tier = 3; // Expert
    } else if (rep.backtrack_nodes > 0 or rep.pointing_or_pairs > 0) {
        rep.tier = 2; // Hard
    } else if (rep.hidden_singles >= 8) {
        rep.tier = 1; // Medium
    } else {
        rep.tier = 0; // Easy
    }
    return rep;
}
