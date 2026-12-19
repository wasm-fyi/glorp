const solver = @import("solver.zig");

pub const Rng = struct {
    state: u64,

    pub fn next(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn shuffle(self: *Rng, slice: []u8) void {
        if (slice.len <= 1) return;
        var i: usize = slice.len - 1;
        while (i > 0) : (i -= 1) {
            const j: usize = @intCast(self.next() % (i + 1));
            const tmp = slice[i];
            slice[i] = slice[j];
            slice[j] = tmp;
        }
    }
};

fn fillBoardRec(b: *solver.BitBoard, rng: *Rng) bool {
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

    var digits: [9]u8 = undefined;
    var n: usize = 0;
    var m = best_cands;
    while (m != 0) {
        const bp: u4 = @intCast(@ctz(m));
        digits[n] = @as(u8, bp) + 1;
        n += 1;
        m &= m - 1;
    }
    rng.shuffle(digits[0..n]);

    for (0..n) |i| {
        b.place(best_idx, digits[i]);
        if (fillBoardRec(b, rng)) return true;
        b.remove(best_idx, digits[i]);
    }
    return false;
}

pub const CarvedPuzzle = struct {
    puzzle: [81]u8,
    solution: [81]u8,
    clues: u8,
    grade: solver.GradeReport,
};

/// Generates a solved 9x9 Sudoku grid and carves 180-degree rotationally symmetric
/// clues down to `min_clues` while proving uniqueness (`countSolutions == 1`) at every step.
pub fn generateUniqueSymmetric(rng: *Rng, min_clues: u8) CarvedPuzzle {
    var b = solver.BitBoard{
        .cells = @splat(0),
        .rows = @splat(0),
        .cols = @splat(0),
        .boxes = @splat(0),
    };

    // Seed the three independent diagonal 3x3 boxes first for instant solving
    inline for (0..3) |box_idx| {
        var digits = [9]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 9 };
        rng.shuffle(&digits);
        const base = box_idx * 3;
        var k: usize = 0;
        for (0..3) |dr| {
            for (0..3) |dc| {
                b.place((base + dr) * 9 + (base + dc), digits[k]);
                k += 1;
            }
        }
    }

    _ = fillBoardRec(&b, rng);
    const full_solution = b.cells;

    // Build 41 symmetric cell pairs (indices 0..40, paired with 80 - idx)
    var order: [41]u8 = undefined;
    for (0..41) |i| {
        order[i] = @intCast(i);
    }
    rng.shuffle(&order);

    var puzzle = full_solution;
    var clues: u8 = 81;

    for (order) |idx_u8| {
        const idx: usize = idx_u8;
        const sym: usize = 80 - idx;
        const cost: u8 = if (idx == sym) 1 else 2;
        if (clues - cost < min_clues) continue;

        const saved_a = puzzle[idx];
        const saved_b = puzzle[sym];
        if (saved_a == 0) continue;

        puzzle[idx] = 0;
        puzzle[sym] = 0;

        if (solver.countSolutions(&puzzle, 2) == 1) {
            clues -= cost;
        } else {
            puzzle[idx] = saved_a;
            puzzle[sym] = saved_b;
        }
    }

    var verified_sol: [81]u8 = undefined;
    const grade = solver.gradePuzzle(&puzzle, &verified_sol);

    return CarvedPuzzle{
        .puzzle = puzzle,
        .solution = verified_sol,
        .clues = clues,
        .grade = grade,
    };
}
