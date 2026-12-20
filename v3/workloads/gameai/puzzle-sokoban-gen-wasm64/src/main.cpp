#include "sokoban.hpp"

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    struct PuzzleSpec {
        int w;
        int h;
        int boxes;
        uint64_t seed;
        uint32_t rev_budget;
        uint32_t fwd_budget;
    };

    const PuzzleSpec specs[6] = {
        { 7, 7, 3, 0x1029384756abcdefULL, 2048, 8192 },
        { 8, 7, 3, 0x2132435465768798ULL, 2560, 8192 },
        { 8, 8, 3, 0x32435465768798a9ULL, 3072, 10240 },
        { 8, 8, 4, 0x435465768798a9baULL, 3072, 12288 },
        { 9, 8, 4, 0x5465768798a9bacbULL, 3072, 12288 },
        { 9, 9, 4, 0x65768798a9bacbdcULL, 3072, 12288 },
    };

    uint64_t h = glorp_fnv1a64_init();

    for (int i = 0; i < 6; i++) {
        // Reset heap per puzzle so each generation + verification has full 2MB scratchpad
        glorp_heap_reset();

        soko::GeneratedPuzzle gen = soko::generate_puzzle(
            specs[i].w, specs[i].h, specs[i].boxes, specs[i].seed, specs[i].rev_budget
        );
        if (gen.pull_depth == 0) {
            return 0xDEAD1000ULL | static_cast<uint64_t>(i);
        }

        soko::SolveResult sol = soko::verify_forward_bfs(
            gen.board, gen.start_state, specs[i].fwd_budget
        );
        if (!sol.solvable || sol.min_pushes == 0) {
            return 0xDEAD2000ULL | static_cast<uint64_t>(i);
        }

        h = glorp_fnv1a64_u64(h, gen.pull_depth);
        h = glorp_fnv1a64_u64(h, gen.box_switches);
        h = glorp_fnv1a64_u64(h, gen.boxes_off_goals);
        h = glorp_fnv1a64_u64(h, gen.reverse_explored);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(gen.difficulty_score));
        h = glorp_fnv1a64_u64(h, sol.solvable ? 1ULL : 0ULL);
        h = glorp_fnv1a64_u64(h, sol.min_pushes);
        h = glorp_fnv1a64_u64(h, sol.explored);
        h = glorp_fnv1a64_u64(h, sol.deadlock_pruned);
        h = glorp_fnv1a64_bytes(h, gen.board.cells, static_cast<size_t>(gen.board.w * gen.board.h));
        h = glorp_fnv1a64_bytes(h, gen.start_state.boxes, static_cast<size_t>(gen.board.num_boxes));
        h = glorp_fnv1a64_u64(h, gen.start_state.player_norm);
    }

    return h;
}
