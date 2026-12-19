const std = @import("std");
const generator = @import("generator.zig");
const solver = @import("solver.zig");

export fn benchmark() u64 {
    var rng = generator.Rng{ .state = 0x8f1a_4c29_d07e_3b51 };
    var hasher = std.hash.XxHash64.init(0x20261218);

    // Carve 16 unique rotationally-symmetric puzzles across Easy..Expert targets
    const targets = [4]u8{ 36, 30, 25, 21 };

    for (0..16) |i| {
        const min_clues = targets[i & 3];
        const carved = generator.generateUniqueSymmetric(&rng, min_clues);

        const sol_board = solver.BitBoard.fromCells(&carved.solution) orelse return 0xDEAD0001;
        if (!sol_board.verifySolvedSimd()) return 0xDEAD0002;

        hasher.update(&carved.puzzle);
        hasher.update(&carved.solution);
        const meta_bytes = [8]u8{
            carved.clues,
            carved.grade.tier,
            @truncate(carved.grade.score),
            @truncate(carved.grade.score >> 8),
            @truncate(carved.grade.naked_singles),
            @truncate(carved.grade.hidden_singles),
            @truncate(carved.grade.pointing_or_pairs),
            carved.grade.max_depth,
        };
        hasher.update(&meta_bytes);
    }

    return hasher.final();
}
