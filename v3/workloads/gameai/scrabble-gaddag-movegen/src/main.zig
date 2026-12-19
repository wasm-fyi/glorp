const std = @import("std");
const gaddag = @import("gaddag.zig");
const brd = @import("board.zig");
const mg = @import("movegen.zig");

/// Deterministic 12 MiB arena in wasm64 linear memory, reset every benchmark() invocation.
var g_arena_buf: [12 * 1024 * 1024]u8 align(32) = undefined;

fn moveBetter(a: mg.Move, b: mg.Move) bool {
    if (a.score != b.score) return a.score > b.score;
    if (a.len != b.len) return a.len > b.len;
    if (a.row != b.row) return a.row < b.row;
    if (a.col != b.col) return a.col < b.col;
    return std.mem.order(u8, a.word[0..a.len], b.word[0..b.len]) == .lt;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    const dawg = gaddag.buildGaddag(alloc) catch return 0;

    var hasher = std.crypto.hash.Blake3.init(.{});
    var dawg_stats = [3]u64{ dawg.raw_trie_nodes, dawg.num_states, dawg.num_arcs };
    hasher.update(std.mem.sliceAsBytes(&dawg_stats));

    const move_buf = alloc.alloc(mg.Move, 4096) catch return 0;
    var board = brd.Board.init();

    // Deterministic 10-turn tactical game using scripted competitive racks (including blanks & Q)
    const turn_racks = [_][]const u8{
        "AEIRST?",
        "QUARTZO",
        "JAZZIN?",
        "DRAGONS",
        "KNIGHTS",
        "WIZARD?",
        "OXIDATE",
        "PLANETS",
        "VECTORS",
        "CASTLE?",
    };

    var total_score: u64 = 0;
    for (turn_racks, 0..) |rack_str, turn| {
        board.recomputeCrossChecks(dawg);
        var rack = mg.Rack.fromLetters(rack_str);
        const rsig = rack.simdSignature();
        const n_moves = mg.generateAllMoves(&board, dawg, &rack, move_buf);

        var best_idx: usize = 0;
        if (n_moves > 0) {
            for (1..n_moves) |i| {
                if (moveBetter(move_buf[i], move_buf[best_idx])) {
                    best_idx = i;
                }
            }
            const best = move_buf[best_idx];
            board.placeWord(best.row, best.col, best.horiz, best.word[0..best.len], best.blank_mask);
            total_score += best.score;

            var turn_info = [7]u64{
                turn,
                n_moves,
                @bitCast(@as(i64, rsig)),
                best.score,
                best.row,
                best.col,
                best.len,
            };
            hasher.update(std.mem.sliceAsBytes(&turn_info));
            hasher.update(best.word[0..best.len]);
        } else {
            var zero_info = [3]u64{ turn, 0, @bitCast(@as(i64, rsig)) };
            hasher.update(std.mem.sliceAsBytes(&zero_info));
        }
    }

    hasher.update(std.mem.asBytes(&total_score));
    hasher.update(std.mem.asBytes(&board.cells));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
