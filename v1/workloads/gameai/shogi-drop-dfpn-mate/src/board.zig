const t = @import("types.zig");

const ZobristTables = struct {
    piece: [2][14][81]u64,
    hand: [2][7][19]u64,
    side_white: u64,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

const ZOBRIST: ZobristTables = blk: {
    @setEvalBranchQuota(20000);
    var seed: u64 = 0x51a9e37b2c4d6f81;
    var tbl: ZobristTables = undefined;
    for (0..2) |c| {
        for (0..14) |k| {
            for (0..81) |sq| {
                tbl.piece[c][k][sq] = splitmix64(&seed);
            }
        }
        for (0..7) |hk| {
            tbl.hand[c][hk][0] = 0;
            for (1..19) |cnt| {
                tbl.hand[c][hk][cnt] = splitmix64(&seed);
            }
        }
    }
    tbl.side_white = splitmix64(&seed);
    break :blk tbl;
};

pub const Board = struct {
    squares: [81]t.Cell,
    hands: [2][7]u8,
    king_sq: [2]u8,
    side: t.Color,
    hash: u64,

    pub fn initEmpty(side: t.Color) Board {
        var b: Board = .{
            .squares = @splat(t.Cell.empty()),
            .hands = @splat(@splat(0)),
            .king_sq = .{ t.NO_SQUARE, t.NO_SQUARE },
            .side = side,
            .hash = if (side == .white) ZOBRIST.side_white else 0,
        };
        _ = &b;
        return b;
    }

    pub fn putPiece(self: *Board, sq: u8, color: t.Color, kind: t.PieceKind) void {
        const idx: usize = sq;
        if (self.squares[idx].occupied) {
            const old = self.squares[idx];
            self.hash ^= ZOBRIST.piece[@intFromEnum(old.color)][@intFromEnum(old.kind)][idx];
        }
        self.squares[idx] = t.Cell.make(color, kind);
        self.hash ^= ZOBRIST.piece[@intFromEnum(color)][@intFromEnum(kind)][idx];
        if (kind == .king) {
            self.king_sq[@intFromEnum(color)] = sq;
        }
    }

    pub fn setHand(self: *Board, color: t.Color, hk: u3, count: u8) void {
        const c = @intFromEnum(color);
        const old_cnt = self.hands[c][hk];
        if (old_cnt < 19) self.hash ^= ZOBRIST.hand[c][hk][old_cnt];
        self.hands[c][hk] = count;
        if (count < 19) self.hash ^= ZOBRIST.hand[c][hk][count];
    }

    pub fn addHand(self: *Board, color: t.Color, hk: u3, delta: i8) void {
        const c = @intFromEnum(color);
        const old_cnt = self.hands[c][hk];
        const new_cnt: u8 = @intCast(@as(i16, old_cnt) + delta);
        self.setHand(color, hk, new_cnt);
    }

    pub fn makeMove(self: *Board, m: t.Move) void {
        const us = self.side;
        const them = us.opp();
        const us_i = @intFromEnum(us);

        if (m.is_drop) {
            const hk: u3 = @intCast(m.from_sq);
            const kind = t.PieceKind.fromHandIndex(hk);
            self.addHand(us, hk, -1);
            self.squares[m.to_sq] = t.Cell.make(us, kind);
            self.hash ^= ZOBRIST.piece[us_i][@intFromEnum(kind)][m.to_sq];
        } else {
            const src = self.squares[m.from_sq];
            self.hash ^= ZOBRIST.piece[us_i][@intFromEnum(src.kind)][m.from_sq];
            self.squares[m.from_sq] = t.Cell.empty();

            if (m.cap_occupied) {
                const cap = self.squares[m.to_sq];
                self.hash ^= ZOBRIST.piece[@intFromEnum(cap.color)][@intFromEnum(cap.kind)][m.to_sq];
                if (cap.kind.toHandIndex()) |chk| {
                    self.addHand(us, chk, 1);
                } else {
                    self.king_sq[@intFromEnum(them)] = t.NO_SQUARE;
                }
            }

            const placed_kind = if (m.promote) src.kind.promote() else src.kind;
            self.squares[m.to_sq] = t.Cell.make(us, placed_kind);
            self.hash ^= ZOBRIST.piece[us_i][@intFromEnum(placed_kind)][m.to_sq];
            if (placed_kind == .king) {
                self.king_sq[us_i] = m.to_sq;
            }
        }

        self.side = them;
        self.hash ^= ZOBRIST.side_white;
    }

    pub fn unmakeMove(self: *Board, m: t.Move) void {
        const them = self.side;
        const us = them.opp();
        const us_i = @intFromEnum(us);

        self.side = us;
        self.hash ^= ZOBRIST.side_white;

        if (m.is_drop) {
            const hk: u3 = @intCast(m.from_sq);
            const kind = t.PieceKind.fromHandIndex(hk);
            self.hash ^= ZOBRIST.piece[us_i][@intFromEnum(kind)][m.to_sq];
            self.squares[m.to_sq] = t.Cell.empty();
            self.addHand(us, hk, 1);
        } else {
            const dst = self.squares[m.to_sq];
            self.hash ^= ZOBRIST.piece[us_i][@intFromEnum(dst.kind)][m.to_sq];
            const orig_kind = m.piece_kind;
            self.squares[m.from_sq] = t.Cell.make(us, orig_kind);
            self.hash ^= ZOBRIST.piece[us_i][@intFromEnum(orig_kind)][m.from_sq];
            if (orig_kind == .king) {
                self.king_sq[us_i] = m.from_sq;
            }

            if (m.cap_occupied) {
                const cap_kind = m.cap_kind;
                self.squares[m.to_sq] = t.Cell.make(them, cap_kind);
                self.hash ^= ZOBRIST.piece[@intFromEnum(them)][@intFromEnum(cap_kind)][m.to_sq];
                if (cap_kind.toHandIndex()) |chk| {
                    self.addHand(us, chk, -1);
                } else {
                    self.king_sq[@intFromEnum(them)] = m.to_sq;
                }
            } else {
                self.squares[m.to_sq] = t.Cell.empty();
            }
        }
    }

    pub fn hasUnpromotedPawnOnFile(self: *const Board, color: t.Color, file_x: usize) bool {
        for (0..9) |y| {
            const cell = self.squares[y * 9 + file_x];
            if (cell.occupied and cell.color == color and cell.kind == .pawn) {
                return true;
            }
        }
        return false;
    }
};

/// Returns true if `attacker` has a piece attacking `target_sq`.
/// `ignore_sq` can optionally be set (e.g., to King's old square during King evasion check).
pub fn isSquareAttacked(b: *const Board, target_sq: u8, attacker: t.Color, ignore_sq: u8) bool {
    const tx: i32 = @intCast(t.xOf(target_sq));
    const ty: i32 = @intCast(t.yOf(target_sq));
    // Forward direction from `attacker`'s perspective: -1 for black, +1 for white.
    // So a piece attacking `target_sq` from `target_sq - fwd` has dy = -fwd relative to target.
    const fwd: i32 = if (attacker == .black) -1 else 1;

    // Check step attackers around target_sq
    // 1. Gold / Tokin / +KY / +KE / +GI: forward-diag, forward, side, backward
    for (t.KING_DIRS) |d| {
        const nx = tx + d.dx;
        const ny = ty + d.dy;
        if (nx < 0 or nx >= 9 or ny < 0 or ny >= 9) continue;
        const nsq: u8 = @intCast(@as(usize, @intCast(ny)) * 9 + @as(usize, @intCast(nx)));
        if (nsq == ignore_sq) continue;
        const c = b.squares[nsq];
        if (!c.occupied or c.color != attacker) continue;

        // Vector from piece to target is (-d.dx, -d.dy)
        const vdx = -d.dx;
        const vdy = -d.dy;
        const is_fwd_ortho = (vdx == 0 and vdy == fwd);
        const is_bwd_ortho = (vdx == 0 and vdy == -fwd);
        const is_side_ortho = (vdy == 0 and (vdx == -1 or vdx == 1));
        const is_fwd_diag = ((vdx == -1 or vdx == 1) and vdy == fwd);
        const is_bwd_diag = ((vdx == -1 or vdx == 1) and vdy == -fwd);

        switch (c.kind) {
            .pawn => if (is_fwd_ortho) return true,
            .silver => if (is_fwd_ortho or is_fwd_diag or is_bwd_diag) return true,
            .gold, .pro_pawn, .pro_lance, .pro_knight, .pro_silver => {
                if (is_fwd_ortho or is_fwd_diag or is_side_ortho or is_bwd_ortho) return true;
            },
            .king, .horse, .dragon => return true,
            else => {},
        }
    }

    // 2. Knight jumps: from piece to target is (+/-1, 2*fwd), so from target to piece is (+/-1, -2*fwd)
    const kny = ty - 2 * fwd;
    if (kny >= 0 and kny < 9) {
        const dxs = [2]i32{ -1, 1 };
        for (dxs) |dx| {
            const knx = tx + dx;
            if (knx >= 0 and knx < 9) {
                const nsq: u8 = @intCast(@as(usize, @intCast(kny)) * 9 + @as(usize, @intCast(knx)));
                const c = b.squares[nsq];
                if (c.occupied and c.color == attacker and c.kind == .knight) return true;
            }
        }
    }

    // 3. Orthogonal sliders: Rook, Dragon, Lance (only from behind target along attacker's forward dir)
    for (t.ORTHO_DIRS) |d| {
        var cx = tx + d.dx;
        var cy = ty + d.dy;
        while (cx >= 0 and cx < 9 and cy >= 0 and cy < 9) {
            const csq: u8 = @intCast(@as(usize, @intCast(cy)) * 9 + @as(usize, @intCast(cx)));
            if (csq == ignore_sq) {
                cx += d.dx;
                cy += d.dy;
                continue;
            }
            const c = b.squares[csq];
            if (c.occupied) {
                if (c.color == attacker) {
                    if (c.kind == .rook or c.kind == .dragon) return true;
                    // Lance slides toward `fwd`, so from target we look in `-fwd` direction (dx == 0, dy == -fwd)
                    if (c.kind == .lance and d.dx == 0 and d.dy == -fwd) return true;
                }
                break;
            }
            cx += d.dx;
            cy += d.dy;
        }
    }

    // 4. Diagonal sliders: Bishop, Horse
    for (t.DIAG_DIRS) |d| {
        var cx = tx + d.dx;
        var cy = ty + d.dy;
        while (cx >= 0 and cx < 9 and cy >= 0 and cy < 9) {
            const csq: u8 = @intCast(@as(usize, @intCast(cy)) * 9 + @as(usize, @intCast(cx)));
            if (csq == ignore_sq) {
                cx += d.dx;
                cy += d.dy;
                continue;
            }
            const c = b.squares[csq];
            if (c.occupied) {
                if (c.color == attacker and (c.kind == .bishop or c.kind == .horse)) return true;
                break;
            }
            cx += d.dx;
            cy += d.dy;
        }
    }

    return false;
}

pub fn inCheck(b: *const Board, king_color: t.Color) bool {
    const ksq = b.king_sq[@intFromEnum(king_color)];
    if (ksq == t.NO_SQUARE) return false;
    return isSquareAttacked(b, ksq, king_color.opp(), t.NO_SQUARE);
}
