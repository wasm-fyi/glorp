const t = @import("types.zig");
const brd = @import("board.zig");

pub const MAX_MOVES = 128;

pub const MoveList = struct {
    moves: [MAX_MOVES]t.Move = undefined,
    len: usize = 0,

    pub fn push(self: *MoveList, m: t.Move) void {
        if (self.len < MAX_MOVES) {
            self.moves[self.len] = m;
            self.len += 1;
        }
    }
};

fn addPieceBoardMoves(
    b: *const brd.Board,
    from_sq: u8,
    kind: t.PieceKind,
    color: t.Color,
    out: *MoveList,
) void {
    const fx: i32 = @intCast(t.xOf(from_sq));
    const fy: i32 = @intCast(t.yOf(from_sq));
    const fwd: i32 = if (color == .black) -1 else 1;

    const pushTarget = struct {
        fn call(board: *const brd.Board, fsq: u8, fy_u: usize, k: t.PieceKind, c: t.Color, nx: i32, ny: i32, list: *MoveList) void {
            if (nx < 0 or nx >= 9 or ny < 0 or ny >= 9) return;
            const tsq: u8 = @intCast(@as(usize, @intCast(ny)) * 9 + @as(usize, @intCast(nx)));
            const dst = board.squares[tsq];
            if (dst.occupied and dst.color == c) return;

            const ty_u: usize = @intCast(ny);
            const can_prom = k.canPromote() and (t.inPromoZone(c, fy_u) or t.inPromoZone(c, ty_u));
            const must_prom = can_prom and t.mustPromote(c, k, ty_u);

            if (can_prom) {
                list.push(.{
                    .from_sq = fsq,
                    .to_sq = tsq,
                    .is_drop = false,
                    .promote = true,
                    .piece_kind = k,
                    .cap_occupied = dst.occupied,
                    .cap_kind = dst.kind,
                });
            }
            if (!must_prom) {
                list.push(.{
                    .from_sq = fsq,
                    .to_sq = tsq,
                    .is_drop = false,
                    .promote = false,
                    .piece_kind = k,
                    .cap_occupied = dst.occupied,
                    .cap_kind = dst.kind,
                });
            }
        }
    }.call;

    const fy_u: usize = @intCast(fy);

    switch (kind) {
        .pawn => pushTarget(b, from_sq, fy_u, kind, color, fx, fy + fwd, out),
        .knight => {
            pushTarget(b, from_sq, fy_u, kind, color, fx - 1, fy + 2 * fwd, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx + 1, fy + 2 * fwd, out);
        },
        .silver => {
            pushTarget(b, from_sq, fy_u, kind, color, fx, fy + fwd, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx - 1, fy + fwd, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx + 1, fy + fwd, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx - 1, fy - fwd, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx + 1, fy - fwd, out);
        },
        .gold, .pro_pawn, .pro_lance, .pro_knight, .pro_silver => {
            pushTarget(b, from_sq, fy_u, kind, color, fx, fy + fwd, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx - 1, fy + fwd, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx + 1, fy + fwd, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx - 1, fy, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx + 1, fy, out);
            pushTarget(b, from_sq, fy_u, kind, color, fx, fy - fwd, out);
        },
        .king => {
            for (t.KING_DIRS) |d| {
                pushTarget(b, from_sq, fy_u, kind, color, fx + d.dx, fy + d.dy, out);
            }
        },
        .lance => {
            var cy = fy + fwd;
            while (cy >= 0 and cy < 9) : (cy += fwd) {
                const tsq: u8 = @intCast(@as(usize, @intCast(cy)) * 9 + @as(usize, @intCast(fx)));
                const dst = b.squares[tsq];
                pushTarget(b, from_sq, fy_u, kind, color, fx, cy, out);
                if (dst.occupied) break;
            }
        },
        .bishop, .horse => {
            for (t.DIAG_DIRS) |d| {
                var cx = fx + d.dx;
                var cy = fy + d.dy;
                while (cx >= 0 and cx < 9 and cy >= 0 and cy < 9) {
                    const tsq: u8 = @intCast(@as(usize, @intCast(cy)) * 9 + @as(usize, @intCast(cx)));
                    const dst = b.squares[tsq];
                    pushTarget(b, from_sq, fy_u, kind, color, cx, cy, out);
                    if (dst.occupied) break;
                    cx += d.dx;
                    cy += d.dy;
                }
            }
            if (kind == .horse) {
                for (t.ORTHO_DIRS) |d| {
                    pushTarget(b, from_sq, fy_u, kind, color, fx + d.dx, fy + d.dy, out);
                }
            }
        },
        .rook, .dragon => {
            for (t.ORTHO_DIRS) |d| {
                var cx = fx + d.dx;
                var cy = fy + d.dy;
                while (cx >= 0 and cx < 9 and cy >= 0 and cy < 9) {
                    const tsq: u8 = @intCast(@as(usize, @intCast(cy)) * 9 + @as(usize, @intCast(cx)));
                    const dst = b.squares[tsq];
                    pushTarget(b, from_sq, fy_u, kind, color, cx, cy, out);
                    if (dst.occupied) break;
                    cx += d.dx;
                    cy += d.dy;
                }
            }
            if (kind == .dragon) {
                for (t.DIAG_DIRS) |d| {
                    pushTarget(b, from_sq, fy_u, kind, color, fx + d.dx, fy + d.dy, out);
                }
            }
        },
    }
}

/// Checks if a defender has ANY legal evasion in the current position (used for uchifuzume detection).
fn hasAnyLegalEvasion(b: *brd.Board) bool {
    var ev: MoveList = .{};
    genEvasionMoves(b, &ev);
    return ev.len > 0;
}

/// Generates all legal checking moves for Attacker (OR node).
/// Enforces Nifu, dead-zone drops, self-check avoidance, and Uchifuzume prohibition.
pub fn genCheckMoves(b: *brd.Board, out: *MoveList) void {
    out.len = 0;
    const us = b.side;
    const them = us.opp();
    const w_ksq = b.king_sq[@intFromEnum(them)];
    if (w_ksq == t.NO_SQUARE) return;

    var pseudo: MoveList = .{};

    // 1. Board piece moves (keep only moves that deliver check and don't leave own King in check)
    for (0..81) |sq| {
        const c = b.squares[sq];
        if (!c.occupied or c.color != us) continue;
        pseudo.len = 0;
        addPieceBoardMoves(b, @intCast(sq), c.kind, us, &pseudo);
        for (pseudo.moves[0..pseudo.len]) |m| {
            b.makeMove(m);
            const gives_chk = brd.inCheck(b, them);
            const self_chk = brd.inCheck(b, us);
            b.unmakeMove(m);
            if (gives_chk and !self_chk) {
                out.push(m);
            }
        }
    }

    // 2. Drop moves that deliver check
    const kx: i32 = @intCast(t.xOf(w_ksq));
    const ky: i32 = @intCast(t.yOf(w_ksq));
    const us_i = @intFromEnum(us);

    // Check-giving squares: empty squares from which dropped piece attacks w_ksq
    // We scan candidate squares around King + rays from King
    var cand_mask: [81]bool = @splat(false);

    // Adjacent 8 squares
    for (t.KING_DIRS) |d| {
        const nx = kx + d.dx;
        const ny = ky + d.dy;
        if (nx >= 0 and nx < 9 and ny >= 0 and ny < 9) {
            const sq = t.sqOf(@intCast(nx), @intCast(ny));
            if (!b.squares[sq].occupied) cand_mask[sq] = true;
        }
    }
    // Knight jump check squares (for Black attacker, drop at ky + 2; for White, ky - 2)
    const atk_fwd: i32 = if (us == .black) -1 else 1;
    const kny = ky - 2 * atk_fwd;
    if (kny >= 0 and kny < 9) {
        if (kx - 1 >= 0) {
            const sq = t.sqOf(@intCast(kx - 1), @intCast(kny));
            if (!b.squares[sq].occupied) cand_mask[sq] = true;
        }
        if (kx + 1 < 9) {
            const sq = t.sqOf(@intCast(kx + 1), @intCast(kny));
            if (!b.squares[sq].occupied) cand_mask[sq] = true;
        }
    }
    // Orthogonal & diagonal ray squares from King
    for (t.ORTHO_DIRS) |d| {
        var cx = kx + d.dx;
        var cy = ky + d.dy;
        while (cx >= 0 and cx < 9 and cy >= 0 and cy < 9) {
            const sq = t.sqOf(@intCast(cx), @intCast(cy));
            if (b.squares[sq].occupied) break;
            cand_mask[sq] = true;
            cx += d.dx;
            cy += d.dy;
        }
    }
    for (t.DIAG_DIRS) |d| {
        var cx = kx + d.dx;
        var cy = ky + d.dy;
        while (cx >= 0 and cx < 9 and cy >= 0 and cy < 9) {
            const sq = t.sqOf(@intCast(cx), @intCast(cy));
            if (b.squares[sq].occupied) break;
            cand_mask[sq] = true;
            cx += d.dx;
            cy += d.dy;
        }
    }

    // Iterate droppable piece kinds (strong/tactical order: gold, silver, knight, lance, bishop, rook, pawn)
    const drop_order = [7]u3{ 4, 3, 2, 1, 5, 6, 0 };
    for (drop_order) |hk| {
        if (b.hands[us_i][hk] == 0) continue;
        const kind = t.PieceKind.fromHandIndex(hk);

        for (0..81) |sq_u| {
            if (!cand_mask[sq_u]) continue;
            const to_sq: u8 = @intCast(sq_u);
            const tx = t.xOf(to_sq);
            const ty = t.yOf(to_sq);

            if (!t.canDropOnRank(us, hk, ty)) continue;
            if (hk == 0 and b.hasUnpromotedPawnOnFile(us, tx)) continue; // Nifu!

            const m: t.Move = .{
                .from_sq = hk,
                .to_sq = to_sq,
                .is_drop = true,
                .promote = false,
                .piece_kind = kind,
                .cap_occupied = false,
                .cap_kind = .pawn,
            };

            b.makeMove(m);
            const gives_chk = brd.inCheck(b, them);
            var legal = gives_chk;
            if (legal and hk == 0) {
                // Check Uchifuzume: Pawn drop must NOT leave Defender with zero legal evasions!
                if (!hasAnyLegalEvasion(b)) {
                    legal = false;
                }
            }
            b.unmakeMove(m);

            if (legal) {
                out.push(m);
            }
        }
    }
}

/// Generates all legal evasion moves for Defender (AND node) when Defender King is in check.
pub fn genEvasionMoves(b: *brd.Board, out: *MoveList) void {
    out.len = 0;
    const us = b.side;
    const them = us.opp();
    const ksq = b.king_sq[@intFromEnum(us)];
    if (ksq == t.NO_SQUARE) return;

    const kx: i32 = @intCast(t.xOf(ksq));
    const ky: i32 = @intCast(t.yOf(ksq));

    // 1. King moves to non-attacked squares
    for (t.KING_DIRS) |d| {
        const nx = kx + d.dx;
        const ny = ky + d.dy;
        if (nx < 0 or nx >= 9 or ny < 0 or ny >= 9) continue;
        const tsq = t.sqOf(@intCast(nx), @intCast(ny));
        const dst = b.squares[tsq];
        if (dst.occupied and dst.color == us) continue;
        if (!brd.isSquareAttacked(b, tsq, them, ksq)) {
            out.push(.{
                .from_sq = ksq,
                .to_sq = tsq,
                .is_drop = false,
                .promote = false,
                .piece_kind = .king,
                .cap_occupied = dst.occupied,
                .cap_kind = dst.kind,
            });
        }
    }

    // Find checking pieces to know if single check (allowing captures/interpositions) or double check
    var checker_sqs: [4]u8 = undefined;
    var num_checkers: usize = 0;
    var block_sqs: [8]u8 = undefined;
    var num_blocks: usize = 0;

    // Scan step checkers & knight checkers & ray checkers around ksq
    const enemy_fwd: i32 = if (them == .black) -1 else 1;

    // Step checks around King
    for (t.KING_DIRS) |d| {
        const nx = kx + d.dx;
        const ny = ky + d.dy;
        if (nx < 0 or nx >= 9 or ny < 0 or ny >= 9) continue;
        const nsq = t.sqOf(@intCast(nx), @intCast(ny));
        const c = b.squares[nsq];
        if (!c.occupied or c.color != them) continue;

        const vdx = -d.dx;
        const vdy = -d.dy;
        const is_fwd_ortho = (vdx == 0 and vdy == enemy_fwd);
        const is_bwd_ortho = (vdx == 0 and vdy == -enemy_fwd);
        const is_side_ortho = (vdy == 0 and (vdx == -1 or vdx == 1));
        const is_fwd_diag = ((vdx == -1 or vdx == 1) and vdy == enemy_fwd);
        const is_bwd_diag = ((vdx == -1 or vdx == 1) and vdy == -enemy_fwd);

        const hits = switch (c.kind) {
            .pawn => is_fwd_ortho,
            .silver => is_fwd_ortho or is_fwd_diag or is_bwd_diag,
            .gold, .pro_pawn, .pro_lance, .pro_knight, .pro_silver => is_fwd_ortho or is_fwd_diag or is_side_ortho or is_bwd_ortho,
            .king, .horse, .dragon => true,
            else => false,
        };
        if (hits and num_checkers < 4) {
            checker_sqs[num_checkers] = nsq;
            num_checkers += 1;
        }
    }

    // Knight checks
    const kny = ky - 2 * enemy_fwd;
    if (kny >= 0 and kny < 9) {
        const dxs = [2]i32{ -1, 1 };
        for (dxs) |dx| {
            const knx = kx + dx;
            if (knx >= 0 and knx < 9) {
                const nsq = t.sqOf(@intCast(knx), @intCast(kny));
                const c = b.squares[nsq];
                if (c.occupied and c.color == them and c.kind == .knight and num_checkers < 4) {
                    checker_sqs[num_checkers] = nsq;
                    num_checkers += 1;
                }
            }
        }
    }

    // Sliding checks (if distance == 1, already recorded in step checks ONLY if kind is horse/dragon,
    // NOT rook/bishop/lance; so check distance >= 1 carefully without duplicating!)
    for (t.ORTHO_DIRS) |d| {
        var cx = kx + d.dx;
        var cy = ky + d.dy;
        var ray_buf: [8]u8 = undefined;
        var ray_len: usize = 0;
        while (cx >= 0 and cx < 9 and cy >= 0 and cy < 9) {
            const csq = t.sqOf(@intCast(cx), @intCast(cy));
            const c = b.squares[csq];
            if (c.occupied) {
                if (c.color == them) {
                    const is_slider = (c.kind == .rook or c.kind == .dragon) or
                        (c.kind == .lance and d.dx == 0 and d.dy == -enemy_fwd);
                    if (is_slider) {
                        // Avoid duplicate if dragon at distance 1
                        var dup = false;
                        for (checker_sqs[0..num_checkers]) |prev| {
                            if (prev == csq) dup = true;
                        }
                        if (!dup and num_checkers < 4) {
                            checker_sqs[num_checkers] = csq;
                            num_checkers += 1;
                        }
                        for (ray_buf[0..ray_len]) |bsq| {
                            if (num_blocks < 8) {
                                block_sqs[num_blocks] = bsq;
                                num_blocks += 1;
                            }
                        }
                    }
                }
                break;
            }
            if (ray_len < 8) {
                ray_buf[ray_len] = csq;
                ray_len += 1;
            }
            cx += d.dx;
            cy += d.dy;
        }
    }

    for (t.DIAG_DIRS) |d| {
        var cx = kx + d.dx;
        var cy = ky + d.dy;
        var ray_buf: [8]u8 = undefined;
        var ray_len: usize = 0;
        while (cx >= 0 and cx < 9 and cy >= 0 and cy < 9) {
            const csq = t.sqOf(@intCast(cx), @intCast(cy));
            const c = b.squares[csq];
            if (c.occupied) {
                if (c.color == them) {
                    const is_slider = (c.kind == .bishop or c.kind == .horse);
                    if (is_slider) {
                        var dup = false;
                        for (checker_sqs[0..num_checkers]) |prev| {
                            if (prev == csq) dup = true;
                        }
                        if (!dup and num_checkers < 4) {
                            checker_sqs[num_checkers] = csq;
                            num_checkers += 1;
                        }
                        for (ray_buf[0..ray_len]) |bsq| {
                            if (num_blocks < 8) {
                                block_sqs[num_blocks] = bsq;
                                num_blocks += 1;
                            }
                        }
                    }
                }
                break;
            }
            if (ray_len < 8) {
                ray_buf[ray_len] = csq;
                ray_len += 1;
            }
            cx += d.dx;
            cy += d.dy;
        }
    }

    // If double check, only King moves are legal
    if (num_checkers != 1) return;

    const target_cap = checker_sqs[0];
    var pseudo: MoveList = .{};

    // 2. Non-king board pieces capturing `target_cap` or moving to `block_sqs`
    for (0..81) |sq_u| {
        const c = b.squares[sq_u];
        if (!c.occupied or c.color != us or c.kind == .king) continue;
        pseudo.len = 0;
        addPieceBoardMoves(b, @intCast(sq_u), c.kind, us, &pseudo);
        for (pseudo.moves[0..pseudo.len]) |m| {
            var resolves = (m.to_sq == target_cap);
            if (!resolves) {
                for (block_sqs[0..num_blocks]) |bsq| {
                    if (m.to_sq == bsq) {
                        resolves = true;
                        break;
                    }
                }
            }
            if (!resolves) continue;

            b.makeMove(m);
            const still_chk = brd.inCheck(b, us);
            b.unmakeMove(m);
            if (!still_chk) {
                out.push(m);
            }
        }
    }

    // 3. Interposition drops (`aigoma`) on `block_sqs`
    if (num_blocks > 0) {
        const us_i = @intFromEnum(us);
        // Drop weakest/cheapest pieces first (pawn, lance, knight, silver, gold, bishop, rook)
        const def_order = [7]u3{ 0, 1, 2, 3, 4, 5, 6 };
        for (def_order) |hk| {
            if (b.hands[us_i][hk] == 0) continue;
            const kind = t.PieceKind.fromHandIndex(hk);
            for (block_sqs[0..num_blocks]) |bsq| {
                const bx = t.xOf(bsq);
                const by = t.yOf(bsq);
                if (!t.canDropOnRank(us, hk, by)) continue;
                if (hk == 0 and b.hasUnpromotedPawnOnFile(us, bx)) continue;
                out.push(.{
                    .from_sq = hk,
                    .to_sq = bsq,
                    .is_drop = true,
                    .promote = false,
                    .piece_kind = kind,
                    .cap_occupied = false,
                    .cap_kind = .pawn,
                });
            }
        }
    }
}
