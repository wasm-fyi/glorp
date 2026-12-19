const board_mod = @import("board.zig");
const eval_mod = @import("eval.zig");

const Board = board_mod.Board;
const MoveList = board_mod.MoveList;
const FullMove = board_mod.FullMove;

pub const RollOutcome = struct {
    d1: u8,
    d2: u8,
    weight: i32, // 1 for doubles, 2 for non-doubles (sum = 36)
};

pub const ALL_21_ROLLS: [21]RollOutcome = blk: {
    var arr: [21]RollOutcome = undefined;
    var k: usize = 0;
    for (1..7) |d1| {
        for (d1..7) |d2| {
            arr[k] = .{
                .d1 = @intCast(d1),
                .d2 = @intCast(d2),
                .weight = if (d1 == d2) 1 else 2,
            };
            k += 1;
        }
    }
    break :blk arr;
};

pub const SearchResult = struct {
    best_move: FullMove,
    expected_equity: i32, // scaled * 36
    legal_count: usize,
    nodes_evaluated: u64,
};

const CandidateScore = struct {
    idx: usize,
    one_ply: i32,
};

/// 2-ply Expectiminimax:
/// - Ply 1: Generate all unique legal full-turn moves for root roll (d1, d2)
/// - Beam-prune to top 10 moves by 1-ply static eval (or all if <= 10)
/// - Chance node: Expand all 21 opponent two-dice outcomes (weight 1 or 2, total 36)
/// - Ply 2: Opponent picks optimal legal response (minimizing root player's equity)
pub fn expectiminimaxBestMove(root: *const Board, d1: u8, d2: u8) SearchResult {
    var root_moves: MoveList = undefined;
    board_mod.generateLegalMoves(root, d1, d2, &root_moves);

    const root_side = root.turn;
    var nodes: u64 = 0;

    if (root_moves.count == 1) {
        const eq = eval_mod.evaluateForSide(&root_moves.items[0].board, root_side);
        return .{
            .best_move = root_moves.items[0],
            .expected_equity = eq * 36,
            .legal_count = 1,
            .nodes_evaluated = 1,
        };
    }

    var cands: [board_mod.MAX_MOVES]CandidateScore = undefined;
    for (0..root_moves.count) |i| {
        cands[i] = .{
            .idx = i,
            .one_ply = eval_mod.evaluateForSide(&root_moves.items[i].board, root_side),
        };
        nodes += 1;
    }

    // Partial selection sort top K=8 candidates by 1-ply equity
    const beam_k = @min(root_moves.count, 8);
    for (0..beam_k) |i| {
        var best_j = i;
        for ((i + 1)..root_moves.count) |j| {
            if (cands[j].one_ply > cands[best_j].one_ply) {
                best_j = j;
            }
        }
        const tmp = cands[i];
        cands[i] = cands[best_j];
        cands[best_j] = tmp;
    }

    var best_idx = cands[0].idx;
    var best_weighted_eq: i32 = -1_000_000_000;
    var opp_moves: MoveList = undefined;

    for (0..beam_k) |ci| {
        const m_idx = cands[ci].idx;
        const after_root = &root_moves.items[m_idx].board;

        var weighted_sum: i32 = 0;
        for (ALL_21_ROLLS) |roll| {
            board_mod.generateLegalMoves(after_root, roll.d1, roll.d2, &opp_moves);
            var opp_best_for_opp: i32 = -1_000_000_000;
            for (0..opp_moves.count) |oi| {
                const opp_eq = eval_mod.evaluateForSide(&opp_moves.items[oi].board, root_side ^ 1);
                if (opp_eq > opp_best_for_opp) {
                    opp_best_for_opp = opp_eq;
                }
                nodes += 1;
            }
            // Root player equity is -opp_best_for_opp
            weighted_sum += roll.weight * (-opp_best_for_opp);
        }

        if (weighted_sum > best_weighted_eq) {
            best_weighted_eq = weighted_sum;
            best_idx = m_idx;
        }
    }

    return .{
        .best_move = root_moves.items[best_idx],
        .expected_equity = best_weighted_eq,
        .legal_count = root_moves.count,
        .nodes_evaluated = nodes,
    };
}
