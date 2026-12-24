// Deterministic 9x9 Sudoku solver using candidate bitmasks and MRV heuristic.

const PUZZLE_1 = [81]u8{
    5, 3, 0, 0, 7, 0, 0, 0, 0,
    6, 0, 0, 1, 9, 5, 0, 0, 0,
    0, 9, 8, 0, 0, 0, 0, 6, 0,
    8, 0, 0, 0, 6, 0, 0, 0, 3,
    4, 0, 0, 8, 0, 3, 0, 0, 1,
    7, 0, 0, 0, 2, 0, 0, 0, 6,
    0, 6, 0, 0, 0, 0, 2, 8, 0,
    0, 0, 0, 4, 1, 9, 0, 0, 5,
    0, 0, 0, 0, 8, 0, 0, 7, 9,
};

const PUZZLE_2 = [81]u8{
    0, 0, 0, 2, 6, 0, 7, 0, 1,
    6, 8, 0, 0, 7, 0, 0, 9, 0,
    1, 9, 0, 0, 0, 4, 5, 0, 0,
    8, 2, 0, 1, 0, 0, 0, 4, 0,
    0, 0, 4, 6, 0, 2, 9, 0, 0,
    0, 5, 0, 0, 0, 3, 0, 2, 8,
    0, 0, 9, 3, 0, 0, 0, 7, 4,
    0, 4, 0, 0, 5, 0, 0, 3, 6,
    7, 0, 3, 0, 1, 8, 0, 0, 0,
};

fn popcount16(v_in: u16) u32 {
    var v = v_in;
    var c: u32 = 0;
    while (v != 0) {
        v &= v - 1;
        c += 1;
    }
    return c;
}

fn solve(board: *[81]u8, rows: *[9]u16, cols: *[9]u16, boxes: *[9]u16) bool {
    var best_idx: usize = 81;
    var best_cnt: u32 = 10;
    var best_mask: u16 = 0;

    for (0..81) |i| {
        if (board[i] != 0) continue;
        const r = i / 9;
        const c = i % 9;
        const b = (r / 3) * 3 + (c / 3);
        const avail: u16 = 0x1FF & ~(rows[r] | cols[c] | boxes[b]);
        if (avail == 0) return false;
        const cnt = popcount16(avail);
        if (cnt < best_cnt) {
            best_cnt = cnt;
            best_idx = i;
            best_mask = avail;
            if (cnt == 1) break;
        }
    }
    if (best_idx == 81) return true;

    const r = best_idx / 9;
    const c = best_idx % 9;
    const b = (r / 3) * 3 + (c / 3);
    var m = best_mask;
    while (m != 0) {
        const bit: u16 = m & (0 -% m);
        m ^= bit;
        var digit: u8 = 1;
        var tmp = bit;
        while (tmp > 1) : (tmp >>= 1) digit += 1;
        board[best_idx] = digit;
        rows[r] |= bit;
        cols[c] |= bit;
        boxes[b] |= bit;
        if (solve(board, rows, cols, boxes)) return true;
        rows[r] ^= bit;
        cols[c] ^= bit;
        boxes[b] ^= bit;
        board[best_idx] = 0;
    }
    return false;
}

export fn benchmark() u32 {
    var board: [81]u8 = undefined;
    var solved: [81]u8 = undefined;
    var rows: [9]u16 = undefined;
    var cols: [9]u16 = undefined;
    var boxes: [9]u16 = undefined;
    var hash: u32 = 0x50D0_C0DE;

    for (0..16) |iter| {
        if ((iter & 1) == 0) {
            @memcpy(board[0..81], PUZZLE_1[0..81]);
        } else {
            @memcpy(board[0..81], PUZZLE_2[0..81]);
        }
        for (0..9) |i| {
            rows[i] = 0;
            cols[i] = 0;
            boxes[i] = 0;
        }
        for (0..81) |i| {
            const v = board[i];
            if (v != 0) {
                const bit: u16 = @as(u16, 1) << @as(u4, @intCast(v - 1));
                rows[i / 9] |= bit;
                cols[i % 9] |= bit;
                boxes[((i / 9) / 3) * 3 + ((i % 9) / 3)] |= bit;
            }
        }
        if (solve(&board, &rows, &cols, &boxes)) {
            @memcpy(solved[0..81], board[0..81]);
            for (0..81) |i| {
                hash = (hash *% 31) ^ solved[i];
            }
        }
    }
    return hash;
}
