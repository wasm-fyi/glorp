#include "kalah.hpp"
#include "glorp_shim.h"

using namespace kalah;

static KalahState make_kalah(uint8_t houses, uint8_t stones_per_pit) {
    KalahState st{};
    st.houses = houses;
    st.side = 0;
    st.ply = 0;
    for (int i = 0; i < houses; ++i) {
        st.pits[i] = stones_per_pit;
        st.pits[houses + 1 + i] = stones_per_pit;
    }
    return st;
}

static uint64_t verify_kats(Solver& solver) {
    uint64_t h = glorp_fnv1a64_init();

    // 1. Free-turn + opposite-pit capture rule KAT
    KalahState cap{};
    cap.houses = 6;
    cap.side = 0;
    cap.pits[4] = 1; // sow pit 4 -> lands in empty pit 5 -> captures pit 7 (5 stones) + 1 = 6!
    cap.pits[7] = 5;
    cap.pits[8] = 2;
    bool ft1 = cap.make_move(4);
    if (ft1 || cap.pits[6] != 6 || cap.pits[5] != 0 || cap.pits[7] != 0 || cap.side != 1) {
        return 0;
    }
    h = glorp_fnv1a64_u64(h, cap.pits[6]);

    // 2. Free-turn chain KAT: pit 5 has 1 stone -> store 6 (free turn), pit 4 has 2 stones -> store 6 (free turn)
    KalahState chain{};
    chain.houses = 6;
    chain.side = 0;
    chain.pits[5] = 1;
    chain.pits[4] = 2;
    chain.pits[7] = 1;
    if (!chain.make_move(5) || chain.side != 0) return 0;
    if (!chain.make_move(4) || chain.side != 0) return 0;
    if (chain.pits[6] != 2) return 0;
    h = glorp_fnv1a64_u64(h, chain.pits[6]);

    // 3. Kalah(3, 2) exact full-game solve from opening position (12 stones total)
    KalahState k32 = make_kalah(3, 2);
    solver.clear_tt();
    auto res32 = solver.solve_iterative(k32, 24);
    if (res32.best_move < 0) return 0;
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int64_t>(res32.score)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(res32.best_move));

    // 4. Kalah(4, 2) exact solve (16 stones)
    KalahState k42 = make_kalah(4, 2);
    solver.clear_tt();
    auto res42 = solver.solve_iterative(k42, 16);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int64_t>(res42.score)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(res42.best_move));

    return h;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    Solver solver(1 << 15); // 32768-entry transposition table (~512 KB)
    uint64_t checksum = verify_kats(solver);
    if (checksum == 0) return 0xDEAD0001ULL;

    // 1. Pie-rule opening evaluation for Kalah(6, 4) across opening moves 0..5
    for (int open_mv = 0; open_mv < 6; ++open_mv) {
        KalahState st = make_kalah(6, 4);
        bool ft = st.make_move(open_mv);
        if (ft) {
            // Optimal free-turn follow-up before P1 gets pie-rule decision
            auto follow = solver.solve_iterative(st, 9);
            if (follow.best_move >= 0) {
                st.make_move(follow.best_move);
            }
        }
        bool should_swap = false;
        auto pie = solver.solve_with_pie_rule(st, 10, &should_swap);
        checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(open_mv));
        checksum = glorp_fnv1a64_u64(checksum, should_swap ? 1ULL : 0ULL);
        checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(static_cast<int64_t>(pie.score)));
        checksum = glorp_fnv1a64_u64(checksum, pie.nodes);
    }

    // 2. Retrograde / endgame exact-solve suite on 8 Kalah(6,4) endgame & late-midgame positions
    uint64_t rng = 0x243f6a8885a308d3ULL;
    for (int pos = 0; pos < 8; ++pos) {
        KalahState st = make_kalah(6, 4);
        // Play 12 pseudo-random valid plies to reach varied mid/endgame stone distributions
        for (int p = 0; p < 14 + pos * 2; ++p) {
            if (st.is_terminal()) break;
            int my_base = st.base_idx(st.side);
            int valid[6];
            int vc = 0;
            for (int m = 0; m < 6; ++m) {
                if (st.pits[my_base + m] > 0) valid[vc++] = m;
            }
            if (vc == 0) break;
            int pick = valid[glorp_splitmix64(&rng) % static_cast<uint64_t>(vc)];
            st.make_move(pick);
        }
        if (st.is_terminal()) continue;
        solver.clear_tt();
        auto res = solver.solve_iterative(st, 12);
        checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(static_cast<int64_t>(res.score)));
        checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(res.best_move));
        checksum = glorp_fnv1a64_u64(checksum, res.nodes);
        checksum = glorp_fnv1a64_u64(checksum, res.tt_hits);
    }

    return checksum;
}
