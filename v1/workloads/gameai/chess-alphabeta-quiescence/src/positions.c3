module positions;
import types;
import board;
import search;

const int NUM_POSITIONS = 8;

struct BenchPosition {
    char* fen;
    int   depth;
}

// Perft verification positions (exact Chess Programming Wiki ground truth)
const char* FEN_STARTPOS = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
const char* FEN_KIWIPETE = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1";
const char* FEN_POS3     = "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1";

// Curated suite of 8 tactical middle-game and endgame chess positions
fn BenchPosition get_position(int idx) {
    switch (idx) {
        case 0:
            // Kiwipete: complex tactical middlegame with castling, pins, captures, tactics
            return { "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 6 };
        case 1:
            // WAC.001: classic forcing sacrifice & mating net (Qg6!)
            return { "2rr3k/pp3pp1/1nnqbN1p/3pN3/2pP4/2P3Q1/PPB4P/R4RK1 w - - 0 1", 7 };
        case 2:
            // Sicilian Dragon Yugoslav Attack: sharp opposite-side castling tactics
            return { "r1bq1rk1/pp2ppbp/2np1np1/8/3NP3/2N1BP2/PPPQ2PP/R3KB1R w KQ - 3 9", 7 };
        case 3:
            // Classical central tension & tactical piece play
            return { "r2q1rk1/ppp2ppp/2n1bn2/2b1p3/3pP3/3P1NP1/PPP1NPBP/R1BQ1RK1 b - - 0 8", 7 };
        case 4:
            // Sharp Italian / Greek Gift kingside attacking motifs
            return { "r1bq1rk1/ppp2ppp/2n2n2/3pp3/1b1P4/2NBPN2/PPP2PPP/R1BQK2R w KQ - 4 6", 7 };
        case 5:
            // Open tactical battle with opposite-side castling and central queen
            return { "2kr1b1r/ppp2ppp/2n1b3/3qP3/3P4/2N2N2/PP3PPP/R1BQ1RK1 b - - 0 10", 7 };
        case 6:
            // Ruy Lopez Chigorin middlegame: discovered attacks and central breaks
            return { "r1b2rk1/2q1bppp/p2p1n2/np2p3/3PP3/2P2N1P/PPB2PP1/RNBQR1K1 w - - 1 12", 7 };
        default:
            // Active rook & minor-piece endgame with passed/connected pawns
            return { "4r1k1/p4ppp/2p2n2/1p2p3/4P3/1BP2P2/PP3KPP/3R4 w - - 0 22", 8 };
    }
}

// Verifies exact move-generation correctness and incremental Zobrist hash integrity.
// Returns total perft nodes if all 3 positions match exact chess ground truth, else 0.
fn ulong verify_perft() {
    Board b;
    bool hash_ok = true;

    // 1. Startpos depth 3 == 8902
    if (!board::parse_fen(&b, FEN_STARTPOS)) return 0;
    ulong n1 = search::perft(&b, 3, true, &hash_ok);
    if (!hash_ok || n1 != 8902) return 0;

    // 2. Kiwipete depth 2 == 2039
    if (!board::parse_fen(&b, FEN_KIWIPETE)) return 0;
    ulong n2 = search::perft(&b, 2, true, &hash_ok);
    if (!hash_ok || n2 != 2039) return 0;

    // 3. Position 3 (en-passant horizontal pin & rook endgame) depth 3 == 2812
    if (!board::parse_fen(&b, FEN_POS3)) return 0;
    ulong n3 = search::perft(&b, 3, true, &hash_ok);
    if (!hash_ok || n3 != 2812) return 0;

    return n1 + n2 + n3;
}
