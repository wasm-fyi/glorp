const t = @import("types.zig");
const brd = @import("board.zig");
const mg = @import("movegen.zig");
const tt_mod = @import("tt.zig");

pub const MAX_DEPTH = 24;

pub const SolveOutcome = struct {
    proved: bool = false,
    disproved: bool = false,
    nodes: u64 = 0,
    pv_len: usize = 0,
    pv: [MAX_DEPTH]t.Move = @splat(t.Move.none()),
    pv_verified: bool = false,
};

pub const DfpnSolver = struct {
    tt: *tt_mod.TranspositionTable,
    nodes: u64 = 0,
    node_limit: u64 = 200_000,
    max_depth: usize = 15,
    path_hashes: [MAX_DEPTH + 2]u64 = @splat(0),

    pub fn solve(self: *DfpnSolver, b: *brd.Board, max_depth: usize, node_limit: u64) SolveOutcome {
        self.nodes = 0;
        self.node_limit = node_limit;
        self.max_depth = @min(max_depth, MAX_DEPTH);

        _ = self.mid(b, t.INF, t.INF, 0, true);

        var out: SolveOutcome = .{ .nodes = self.nodes };
        if (self.tt.lookup(b.hash, true)) |root_e| {
            if (root_e.phi == 0) {
                out.proved = true;
                out.pv_verified = self.extractAndVerifyPv(b, &out);
            } else if (root_e.delta == 0) {
                out.disproved = true;
            }
        }
        return out;
    }

    fn isOnPath(self: *const DfpnSolver, hash: u64, depth: usize) bool {
        for (0..depth) |i| {
            if (self.path_hashes[i] == hash) return true;
        }
        return false;
    }

    fn lookupChild(self: *DfpnSolver, b: *const brd.Board, child_is_or: bool) struct { phi: u32, delta: u32 } {
        if (self.tt.lookup(b.hash, child_is_or)) |e| {
            return .{ .phi = e.phi, .delta = e.delta };
        }
        return .{ .phi = 1, .delta = 1 };
    }

    fn mid(self: *DfpnSolver, b: *brd.Board, th_phi: u32, th_delta: u32, depth: usize, is_or: bool) struct { phi: u32, delta: u32 } {
        if (self.tt.lookup(b.hash, is_or)) |e| {
            if (e.phi >= th_phi or e.delta >= th_delta or e.phi == 0 or e.delta == 0) {
                return .{ .phi = e.phi, .delta = e.delta };
            }
        }

        if (depth >= self.max_depth) {
            // Depth cap: cannot prove beyond max_depth
            const phi_cap: u32 = if (is_or) t.INF else 0;
            const delta_cap: u32 = if (is_or) 0 else t.INF;
            self.tt.store(b.hash, is_or, phi_cap, delta_cap, 0);
            return .{ .phi = phi_cap, .delta = delta_cap };
        }

        if (self.nodes >= self.node_limit) {
            return .{ .phi = 1, .delta = 1 };
        }
        self.nodes += 1;

        var moves: mg.MoveList = .{};
        if (is_or) {
            mg.genCheckMoves(b, &moves);
        } else {
            mg.genEvasionMoves(b, &moves);
        }

        // Terminal checks:
        // OR node with 0 checks -> Attacker loses (pn=INF, dn=0 => phi=INF, delta=0)
        // AND node with 0 evasions -> Checkmate! Attacker wins (pn=0, dn=INF => phi=INF, delta=0 because phi=dn, delta=pn!)
        if (moves.len == 0) {
            self.tt.store(b.hash, is_or, t.INF, 0, 0);
            return .{ .phi = t.INF, .delta = 0 };
        }

        self.path_hashes[depth] = b.hash;

        var child_phi: [mg.MAX_MOVES]u32 = undefined;
        var child_delta: [mg.MAX_MOVES]u32 = undefined;
        var best_move_raw: u32 = moves.moves[0].raw();

        while (true) {
            var min_delta: u32 = t.INF;
            var second_delta: u32 = t.INF;
            var sum_phi: u64 = 0;
            var best_idx: usize = 0;

            for (0..moves.len) |i| {
                b.makeMove(moves.moves[i]);
                var cphi: u32 = 1;
                var cdelta: u32 = 1;
                if (self.isOnPath(b.hash, depth + 1)) {
                    // Repetition on path: perpetual check favors Defender (pn=0? No, pn=INF, dn=0).
                    // If child is AND (from OR), pn=INF, dn=0 => phi=dn=0, delta=pn=INF.
                    // If child is OR (from AND), pn=INF, dn=0 => phi=pn=INF, delta=dn=0.
                    if (is_or) {
                        cphi = 0;
                        cdelta = t.INF;
                    } else {
                        cphi = t.INF;
                        cdelta = 0;
                    }
                } else {
                    const st = self.lookupChild(b, !is_or);
                    cphi = st.phi;
                    cdelta = st.delta;
                }
                b.unmakeMove(moves.moves[i]);

                child_phi[i] = cphi;
                child_delta[i] = cdelta;
                sum_phi +|= cphi;

                if (cdelta < min_delta) {
                    second_delta = min_delta;
                    min_delta = cdelta;
                    best_idx = i;
                } else if (cdelta < second_delta) {
                    second_delta = cdelta;
                }
            }

            const cur_phi: u32 = min_delta;
            const cur_delta: u32 = if (sum_phi >= t.INF) t.INF else @intCast(sum_phi);
            best_move_raw = moves.moves[best_idx].raw();

            if (cur_phi >= th_phi or cur_delta >= th_delta or self.nodes >= self.node_limit) {
                self.tt.store(b.hash, is_or, cur_phi, cur_delta, best_move_raw);
                return .{ .phi = cur_phi, .delta = cur_delta };
            }

            // Compute recursive thresholds for best_idx
            const c_th_phi_u64: u64 = @as(u64, th_delta) -| (sum_phi -| child_phi[best_idx]);
            const c_th_phi: u32 = if (c_th_phi_u64 >= t.INF) t.INF else @intCast(c_th_phi_u64);
            const sec_plus_1: u32 = if (second_delta >= t.INF) t.INF else second_delta +| 1;
            const c_th_delta: u32 = @min(th_phi, sec_plus_1);

            b.makeMove(moves.moves[best_idx]);
            _ = self.mid(b, c_th_phi, c_th_delta, depth + 1, !is_or);
            b.unmakeMove(moves.moves[best_idx]);
        }
    }

    fn extractAndVerifyPv(self: *DfpnSolver, orig: *const brd.Board, out: *SolveOutcome) bool {
        var b = orig.*;
        var is_or = true;
        var ply: usize = 0;

        while (ply < self.max_depth) {
            if (!is_or) {
                var ev: mg.MoveList = .{};
                mg.genEvasionMoves(&b, &ev);
                if (ev.len == 0) {
                    out.pv_len = ply;
                    return brd.inCheck(&b, .white);
                }
            }
            const e = self.tt.lookup(b.hash, is_or) orelse break;
            if (e.best_move == 0) break;
            const m: t.Move = @bitCast(e.best_move);
            out.pv[ply] = m;
            b.makeMove(m);
            ply += 1;
            is_or = !is_or;
        }
        out.pv_len = ply;
        var ev_end: mg.MoveList = .{};
        if (!is_or) {
            mg.genEvasionMoves(&b, &ev_end);
            return ev_end.len == 0 and brd.inCheck(&b, .white);
        }
        return false;
    }
};
