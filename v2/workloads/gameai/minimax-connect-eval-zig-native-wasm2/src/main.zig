const COLS: usize = 7;
const ROWS: usize = 6;
const BOARD_LEN: usize = COLS * ROWS;

var board: [BOARD_LEN]i8 = undefined;
var board_init: [BOARD_LEN]i8 = undefined;
var heights: [COLS]u8 = undefined;
var heights_init: [COLS]u8 = undefined;

fn checkWin(player: i8) bool {
    // Horizontal
    for (0..ROWS) |r| {
        for (0..COLS - 3) |c| {
            const idx = r * COLS + c;
            if (board[idx] == player and board[idx + 1] == player and board[idx + 2] == player and board[idx + 3] == player) return true;
        }
    }
    // Vertical
    for (0..ROWS - 3) |r| {
        for (0..COLS) |c| {
            const idx = r * COLS + c;
            if (board[idx] == player and board[idx + COLS] == player and board[idx + 2 * COLS] == player and board[idx + 3 * COLS] == player) return true;
        }
    }
    // Diagonals
    for (0..ROWS - 3) |r| {
        for (0..COLS - 3) |c| {
            const idx = r * COLS + c;
            if (board[idx] == player and board[idx + COLS + 1] == player and board[idx + 2 * COLS + 2] == player and board[idx + 3 * COLS + 3] == player) return true;
            const ridx = r * COLS + (c + 3);
            if (board[ridx] == player and board[ridx + COLS - 1] == player and board[ridx + 2 * COLS - 2] == player and board[ridx + 3 * COLS - 3] == player) return true;
        }
    }
    return false;
}

fn evalBoard() i32 {
    const col_w = [COLS]i32{ 1, 2, 4, 7, 4, 2, 1 };
    var score: i32 = 0;
    for (0..ROWS) |r| {
        for (0..COLS) |c| {
            const cell = board[r * COLS + c];
            if (cell != 0) score += @as(i32, cell) * col_w[c];
        }
    }
    return score;
}

fn alphabeta(depth: u8, alpha_in: i32, beta_in: i32, player: i8) i32 {
    if (checkWin(-player)) return -1000 - @as(i32, depth);
    if (depth == 0) return evalBoard() * @as(i32, player);

    const order = [COLS]usize{ 3, 2, 4, 1, 5, 0, 6 };
    var alpha = alpha_in;
    var best: i32 = -10000;

    for (order) |c| {
        if (heights[c] >= ROWS) continue;
        const r: usize = heights[c];
        board[r * COLS + c] = player;
        heights[c] += 1;

        const val = -alphabeta(depth - 1, -beta_in, -alpha, -player);

        heights[c] -= 1;
        board[r * COLS + c] = 0;

        if (val > best) best = val;
        if (val > alpha) alpha = val;
        if (alpha >= beta_in) break;
    }
    return if (best == -10000) 0 else best;
}

export fn benchmark() u32 {
    var acc: u32 = 0x811c9dc5;
    var rng: u32 = 0x98765432;

    for (0..10) |_| {
        for (0..BOARD_LEN) |i| board_init[i] = 0;
        for (0..COLS) |c| heights_init[c] = 0;

        // Play 8 deterministic opening plies.
        var turn: i8 = 1;
        for (0..8) |_| {
            rng = rng *% 1664525 +% 1013904223;
            const c: usize = @intCast((rng >> 20) % COLS);
            if (heights_init[c] < ROWS) {
                board_init[@as(usize, heights_init[c]) * COLS + c] = turn;
                heights_init[c] += 1;
                turn = -turn;
            }
        }

        @memcpy(board[0..BOARD_LEN], board_init[0..BOARD_LEN]);
        @memcpy(heights[0..COLS], heights_init[0..COLS]);

        const sc = alphabeta(4, -10000, 10000, turn);
        acc = (acc *% 16777619) ^ @as(u32, @bitCast(sc));
    }
    return acc;
}
