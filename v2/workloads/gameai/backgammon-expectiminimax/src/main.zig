const board_mod = @import("board.zig");
const search_mod = @import("search.zig");
const Board = board_mod.Board;

inline fn mix64(h: u64, v: u64) u64 {
    var x = (h ^ v) *% 0x9E3779B97F4A7C15;
    x ^= x >> 30;
    x *%= 0xBF58476D1CE4E5B9;
    x ^= x >> 27;
    return x ^ (x >> 31);
}

fn makePrimeVsAnchorBoard() Board {
    var b = Board{
        .pts = @splat(0),
        .bar_w = 1,
        .bar_b = 0,
        .off_w = 0,
        .off_b = 0,
        .turn = 0,
    };
    b.pts[21] = 2;
    b.pts[12] = 3;
    b.pts[7] = 2;
    b.pts[6] = 2;
    b.pts[5] = 3;
    b.pts[4] = 2;

    b.pts[1] = -2;
    b.pts[10] = -3;
    b.pts[16] = -3;
    b.pts[18] = -3;
    b.pts[19] = -2;
    b.pts[20] = -2;
    return b;
}

fn makeBearoffRaceBoard() Board {
    var b = Board{
        .pts = @splat(0),
        .bar_w = 0,
        .bar_b = 0,
        .off_w = 3,
        .off_b = 2,
        .turn = 0,
    };
    b.pts[5] = 3;
    b.pts[4] = 3;
    b.pts[3] = 2;
    b.pts[2] = 2;
    b.pts[1] = 1;
    b.pts[0] = 1;

    b.pts[18] = -1;
    b.pts[19] = -2;
    b.pts[20] = -3;
    b.pts[21] = -3;
    b.pts[22] = -2;
    b.pts[23] = -2;
    return b;
}

export fn benchmark() u64 {
    var checksum: u64 = 14695981039346656037;

    // 1. Evaluate classic opening rolls on standard Backgammon board
    const opening_rolls = [_][2]u8{
        .{ 3, 1 },
        .{ 6, 1 },
        .{ 4, 2 },
        .{ 6, 5 },
        .{ 5, 3 },
    };
    const std_board = Board.standard();
    for (opening_rolls) |r| {
        const res = search_mod.expectiminimaxBestMove(&std_board, r[0], r[1]);
        checksum = mix64(checksum, res.best_move.board_hash);
        checksum = mix64(checksum, @as(u64, @bitCast(@as(i64, res.expected_equity))));
        checksum = mix64(checksum, res.legal_count);
        checksum = mix64(checksum, res.nodes_evaluated);
    }

    // 2. Mid-game contact / prime / bar entry + self-play 6-ply game rollout
    var cur = makePrimeVsAnchorBoard();
    var rng: u64 = 0x4241434B47414D4D;
    for (0..6) |ply| {
        rng = mix64(rng, ply);
        const d1: u8 = @intCast((rng % 6) + 1);
        const d2: u8 = @intCast(((rng >> 8) % 6) + 1);
        const res = search_mod.expectiminimaxBestMove(&cur, d1, d2);
        checksum = mix64(checksum, res.best_move.board_hash);
        checksum = mix64(checksum, @as(u64, @bitCast(@as(i64, res.expected_equity))));
        checksum = mix64(checksum, res.nodes_evaluated);
        cur = res.best_move.board;
    }

    // 3. Pure bearing-off race with doubles & mixed rolls
    var race = makeBearoffRaceBoard();
    const race_rolls = [_][2]u8{ .{ 6, 4 }, .{ 5, 5 }, .{ 3, 2 }, .{ 6, 1 } };
    for (race_rolls) |r| {
        const res = search_mod.expectiminimaxBestMove(&race, r[0], r[1]);
        checksum = mix64(checksum, res.best_move.board_hash);
        checksum = mix64(checksum, @as(u64, @bitCast(@as(i64, res.expected_equity))));
        checksum = mix64(checksum, res.legal_count);
        race = res.best_move.board;
    }

    return checksum;
}
