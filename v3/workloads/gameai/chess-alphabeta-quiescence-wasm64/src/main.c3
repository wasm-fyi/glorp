module main;
import types;
import attacks;
import board;
import eval;
import search;
import positions;

fn ulong benchmark() @export("benchmark") {
    // 1. Initialize magic-bitboard attack tables (with strict collision verification),
    //    Zobrist hash keys, and pawn-structure evaluation masks.
    if (!attacks::init_attacks()) {
        return 0xDEAD0001;
    }
    board::init_zobrist();
    eval::init_eval();

    // 2. Exact perft + incremental Zobrist hash self-checks
    ulong perft_total = positions::verify_perft();
    if (perft_total != 13753) {
        return 0xDEAD0002;
    }

    ulong checksum = types::FNV_OFFSET;
    checksum = types::fnv1a_mix_u64(checksum, perft_total);

    // 3. Iterative-deepening PVS + alpha-beta + quiescence search across 8 tactical positions
    Board b;
    ulong total_nodes = 0;
    ulong total_qnodes = 0;

    for (int i = 0; i < positions::NUM_POSITIONS; i++) {
        BenchPosition pos = positions::get_position(i);
        if (!board::parse_fen(&b, pos.fen)) {
            return 0xDEAD0003;
        }

        SearchStats st = search::search_position(&b, pos.depth);
        if (st.best_move == types::MOVE_NONE || st.nodes == 0) {
            return 0xDEAD0004;
        }

        total_nodes += st.nodes;
        total_qnodes += st.qnodes;

        checksum = types::fnv1a_mix_u64(checksum, (ulong)st.best_move);
        checksum = types::fnv1a_mix_u64(checksum, (ulong)(long)st.best_score);
        checksum = types::fnv1a_mix_u64(checksum, st.nodes);
        checksum = types::fnv1a_mix_u64(checksum, st.qnodes);
        checksum = types::fnv1a_mix_u64(checksum, st.tt_hits);
        checksum = types::fnv1a_mix_u64(checksum, st.cutoffs);
    }

    checksum = types::fnv1a_mix_u64(checksum, total_nodes);
    checksum = types::fnv1a_mix_u64(checksum, total_qnodes);

    return checksum;
}
