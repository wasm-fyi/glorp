const t = @import("types.zig");
const brd = @import("board.zig");

pub const PuzzleSpec = struct {
    name: []const u8,
    max_depth: usize,
    expect_mate: bool,
    board: brd.Board,
};

fn sq(file_1_to_9: usize, rank_1_to_9: usize) u8 {
    // Shogi coordinates: file 9 is x=0 .. file 1 is x=8; rank 1 is y=0 .. rank 9 is y=8
    return t.sqOf(9 - file_1_to_9, rank_1_to_9 - 1);
}

pub fn buildPuzzleSuite() [8]PuzzleSpec {
    var suite: [8]PuzzleSpec = undefined;

    // 1. 3-te: Gold drop + Rook promotion mate (Head Gold / Dragon)
    {
        var b = brd.Board.initEmpty(.black);
        b.putPiece(sq(2, 1), .white, .king);
        b.putPiece(sq(1, 1), .white, .lance);
        b.putPiece(sq(3, 1), .white, .silver);
        b.putPiece(sq(1, 2), .white, .pawn);
        b.putPiece(sq(2, 4), .black, .rook);
        b.putPiece(sq(3, 3), .black, .pawn);
        b.setHand(.black, 4, 1); // Gold in hand
        b.setHand(.white, 0, 2); // Pawns for interposition test
        suite[0] = .{ .name = "3te-rook-gold-drop", .max_depth = 7, .expect_mate = true, .board = b };
    }

    // 2. 3-te: Uchifuzume trap! Black has Pawn + Gold in hand; immediate P*2b is illegal uchifuzume,
    // so Black must sacrifice Gold or check with Bishop/Silver first!
    {
        var b = brd.Board.initEmpty(.black);
        b.putPiece(sq(2, 1), .white, .king);
        b.putPiece(sq(1, 1), .white, .lance);
        b.putPiece(sq(1, 3), .white, .pawn);
        b.putPiece(sq(3, 2), .white, .pawn);
        b.putPiece(sq(2, 3), .black, .gold);
        b.putPiece(sq(4, 3), .black, .bishop);
        b.setHand(.black, 0, 1); // Pawn in hand
        b.setHand(.black, 4, 1); // Gold in hand
        suite[1] = .{ .name = "3te-uchifuzume-avoid", .max_depth = 7, .expect_mate = true, .board = b };
    }

    // 3. 3-te: Knight drop + Silver promotion mate
    {
        var b = brd.Board.initEmpty(.black);
        b.putPiece(sq(1, 2), .white, .king);
        b.putPiece(sq(1, 1), .white, .lance);
        b.putPiece(sq(2, 1), .white, .knight);
        b.putPiece(sq(3, 3), .black, .silver);
        b.putPiece(sq(1, 4), .black, .pawn);
        b.setHand(.black, 2, 1); // Knight in hand
        b.setHand(.black, 4, 1); // Gold in hand
        suite[2] = .{ .name = "3te-knight-silver", .max_depth = 7, .expect_mate = true, .board = b };
    }

    // 4. 5-te: Classic Dragon + Horse + Gold drop chase along top rank
    {
        var b = brd.Board.initEmpty(.black);
        b.putPiece(sq(3, 1), .white, .king);
        b.putPiece(sq(1, 1), .white, .lance);
        b.putPiece(sq(1, 2), .white, .pawn);
        b.putPiece(sq(4, 2), .white, .silver);
        b.putPiece(sq(2, 3), .black, .rook);
        b.putPiece(sq(5, 3), .black, .horse);
        b.setHand(.black, 4, 1); // Gold
        b.setHand(.white, 3, 1); // Silver for defense
        suite[3] = .{ .name = "5te-dragon-horse", .max_depth = 9, .expect_mate = true, .board = b };
    }

    // 5. 5-te: Bishop sacrifice + Gold + Rook drop
    {
        var b = brd.Board.initEmpty(.black);
        b.putPiece(sq(2, 2), .white, .king);
        b.putPiece(sq(1, 1), .white, .lance);
        b.putPiece(sq(3, 1), .white, .gold);
        b.putPiece(sq(1, 3), .white, .pawn);
        b.putPiece(sq(4, 4), .black, .bishop);
        b.putPiece(sq(2, 5), .black, .lance);
        b.setHand(.black, 6, 1); // Rook
        b.setHand(.black, 4, 1); // Gold
        b.setHand(.white, 0, 1);
        suite[4] = .{ .name = "5te-bishop-rook-drop", .max_depth = 9, .expect_mate = true, .board = b };
    }

    // 6. 5-te: Double-Gold + Silver promotion net
    {
        var b = brd.Board.initEmpty(.black);
        b.putPiece(sq(1, 3), .white, .king);
        b.putPiece(sq(1, 1), .white, .lance);
        b.putPiece(sq(2, 1), .white, .knight);
        b.putPiece(sq(2, 4), .black, .silver);
        b.putPiece(sq(3, 2), .black, .dragon);
        b.setHand(.black, 4, 2); // 2 Golds
        b.setHand(.white, 0, 1);
        suite[5] = .{ .name = "5te-double-gold", .max_depth = 9, .expect_mate = true, .board = b };
    }

    // 7. 7-te: Extended Rook/Knight/Gold/Silver combination
    {
        var b = brd.Board.initEmpty(.black);
        b.putPiece(sq(4, 1), .white, .king);
        b.putPiece(sq(5, 1), .white, .gold);
        b.putPiece(sq(3, 2), .white, .pawn);
        b.putPiece(sq(5, 2), .white, .pawn);
        b.putPiece(sq(2, 2), .black, .rook);
        b.putPiece(sq(3, 4), .black, .knight);
        b.putPiece(sq(6, 3), .black, .bishop);
        b.setHand(.black, 4, 1); // Gold
        b.setHand(.black, 3, 1); // Silver
        b.setHand(.white, 0, 1);
        suite[6] = .{ .name = "7te-extended-combo", .max_depth = 11, .expect_mate = true, .board = b };
    }

    // 8. Non-mate (disproved) position: King has open escape to file 6/7!
    {
        var b = brd.Board.initEmpty(.black);
        b.putPiece(sq(5, 2), .white, .king);
        b.putPiece(sq(4, 1), .white, .gold);
        b.putPiece(sq(5, 4), .black, .silver);
        b.setHand(.black, 4, 1); // Only 1 Gold in hand, not enough to mate open King
        b.setHand(.white, 4, 1);
        suite[7] = .{ .name = "no-mate-escape", .max_depth = 7, .expect_mate = false, .board = b };
    }

    return suite;
}
