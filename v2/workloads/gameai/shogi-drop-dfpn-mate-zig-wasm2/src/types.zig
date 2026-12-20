pub const INF: u32 = 100_000_000;
pub const NO_SQUARE: u8 = 255;

pub const Color = enum(u1) {
    black = 0, // Attacker (moves toward rank 0)
    white = 1, // Defender (moves toward rank 8)

    pub fn opp(self: Color) Color {
        return if (self == .black) .white else .black;
    }
};

pub const PieceKind = enum(u4) {
    pawn = 0,
    lance = 1,
    knight = 2,
    silver = 3,
    gold = 4,
    bishop = 5,
    rook = 6,
    king = 7,
    pro_pawn = 8,
    pro_lance = 9,
    pro_knight = 10,
    pro_silver = 11,
    horse = 12,
    dragon = 13,

    pub fn canPromote(self: PieceKind) bool {
        return switch (self) {
            .pawn, .lance, .knight, .silver, .bishop, .rook => true,
            else => false,
        };
    }

    pub fn promote(self: PieceKind) PieceKind {
        return switch (self) {
            .pawn => .pro_pawn,
            .lance => .pro_lance,
            .knight => .pro_knight,
            .silver => .pro_silver,
            .bishop => .horse,
            .rook => .dragon,
            else => self,
        };
    }

    pub fn unpromote(self: PieceKind) PieceKind {
        return switch (self) {
            .pro_pawn => .pawn,
            .pro_lance => .lance,
            .pro_knight => .knight,
            .pro_silver => .silver,
            .horse => .bishop,
            .dragon => .rook,
            else => self,
        };
    }

    pub fn toHandIndex(self: PieceKind) ?u3 {
        return switch (self.unpromote()) {
            .pawn => 0,
            .lance => 1,
            .knight => 2,
            .silver => 3,
            .gold => 4,
            .bishop => 5,
            .rook => 6,
            .king => null,
            else => unreachable,
        };
    }

    pub fn fromHandIndex(idx: u3) PieceKind {
        return switch (idx) {
            0 => .pawn,
            1 => .lance,
            2 => .knight,
            3 => .silver,
            4 => .gold,
            5 => .bishop,
            6 => .rook,
            7 => unreachable,
        };
    }
};

pub const Cell = packed struct(u8) {
    occupied: bool = false,
    color: Color = .black,
    kind: PieceKind = .pawn,
    _pad: u2 = 0,

    pub fn empty() Cell {
        return .{ .occupied = false, .color = .black, .kind = .pawn, ._pad = 0 };
    }

    pub fn make(color: Color, kind: PieceKind) Cell {
        return .{ .occupied = true, .color = color, .kind = kind, ._pad = 0 };
    }
};

pub const Move = packed struct(u32) {
    from_sq: u8 = 0, // 0..80 for board move, or hand index 0..6 when is_drop = true
    to_sq: u8 = 0,   // 0..80
    is_drop: bool = false,
    promote: bool = false,
    piece_kind: PieceKind = .pawn,
    cap_occupied: bool = false,
    cap_kind: PieceKind = .pawn,
    _pad: u5 = 0,

    pub fn none() Move {
        return @bitCast(@as(u32, 0));
    }

    pub fn isNone(self: Move) bool {
        return @as(u32, @bitCast(self)) == 0;
    }

    pub fn raw(self: Move) u32 {
        return @bitCast(self);
    }
};

pub fn sqOf(x: usize, y: usize) u8 {
    return @intCast(y * 9 + x);
}

pub fn xOf(sq: u8) usize {
    return @as(usize, sq) % 9;
}

pub fn yOf(sq: u8) usize {
    return @as(usize, sq) / 9;
}

pub fn inPromoZone(color: Color, y: usize) bool {
    return if (color == .black) y <= 2 else y >= 6;
}

pub fn mustPromote(color: Color, kind: PieceKind, to_y: usize) bool {
    return switch (kind) {
        .pawn, .lance => if (color == .black) to_y == 0 else to_y == 8,
        .knight => if (color == .black) to_y <= 1 else to_y >= 7,
        else => false,
    };
}

pub fn canDropOnRank(color: Color, hand_idx: u3, to_y: usize) bool {
    return switch (hand_idx) {
        0, 1 => if (color == .black) to_y > 0 else to_y < 8,
        2 => if (color == .black) to_y > 1 else to_y < 7,
        else => true,
    };
}

pub const Dir = struct { dx: i8, dy: i8 };

pub const ORTHO_DIRS = [4]Dir{
    .{ .dx = 0, .dy = -1 },
    .{ .dx = 0, .dy = 1 },
    .{ .dx = -1, .dy = 0 },
    .{ .dx = 1, .dy = 0 },
};

pub const DIAG_DIRS = [4]Dir{
    .{ .dx = -1, .dy = -1 },
    .{ .dx = 1, .dy = -1 },
    .{ .dx = -1, .dy = 1 },
    .{ .dx = 1, .dy = 1 },
};

pub const KING_DIRS = [8]Dir{
    .{ .dx = 0, .dy = -1 },
    .{ .dx = 1, .dy = -1 },
    .{ .dx = -1, .dy = -1 },
    .{ .dx = -1, .dy = 0 },
    .{ .dx = 1, .dy = 0 },
    .{ .dx = 0, .dy = 1 },
    .{ .dx = 1, .dy = 1 },
    .{ .dx = -1, .dy = 1 },
};
