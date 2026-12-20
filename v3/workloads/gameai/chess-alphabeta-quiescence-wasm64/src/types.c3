module types;

// Colors
const int WHITE = 0;
const int BLACK = 1;
const int BOTH  = 2;

// Piece types (0..5)
const int PAWN          = 0;
const int KNIGHT        = 1;
const int BISHOP        = 2;
const int ROOK          = 3;
const int QUEEN         = 4;
const int KING          = 5;
const int NO_PIECE_TYPE = 6;

// Colored pieces (0..11)
const int WP       = 0;
const int WN       = 1;
const int WB       = 2;
const int WR       = 3;
const int WQ       = 4;
const int WK       = 5;
const int BP       = 6;
const int BN       = 7;
const int BB       = 8;
const int BR       = 9;
const int BQ       = 10;
const int BK       = 11;
const int NO_PIECE = 12;

// Special squares
const int NO_SQ = 64;

// Named squares used in castling and move generation
const int SQ_A1 = 0;
const int SQ_B1 = 1;
const int SQ_C1 = 2;
const int SQ_D1 = 3;
const int SQ_E1 = 4;
const int SQ_F1 = 5;
const int SQ_G1 = 6;
const int SQ_H1 = 7;
const int SQ_A8 = 56;
const int SQ_B8 = 57;
const int SQ_C8 = 58;
const int SQ_D8 = 59;
const int SQ_E8 = 60;
const int SQ_F8 = 61;
const int SQ_G8 = 62;
const int SQ_H8 = 63;

// Castling rights bitmask
const int CASTLE_WK = 1;
const int CASTLE_WQ = 2;
const int CASTLE_BK = 4;
const int CASTLE_BQ = 8;

// File and rank bitboard masks
const ulong FILE_A     = 0x0101010101010101;
const ulong FILE_B     = 0x0202020202020202;
const ulong FILE_C     = 0x0404040404040404;
const ulong FILE_D     = 0x0808080808080808;
const ulong FILE_E     = 0x1010101010101010;
const ulong FILE_F     = 0x2020202020202020;
const ulong FILE_G     = 0x4040404040404040;
const ulong FILE_H     = 0x8080808080808080;
const ulong NOT_FILE_A = ~FILE_A;
const ulong NOT_FILE_H = ~FILE_H;
const ulong NOT_FILE_AB = ~(FILE_A | FILE_B);
const ulong NOT_FILE_GH = ~(FILE_G | FILE_H);

const ulong RANK_1 = 0x00000000000000FF;
const ulong RANK_2 = 0x000000000000FF00;
const ulong RANK_3 = 0x0000000000FF0000;
const ulong RANK_4 = 0x00000000FF000000;
const ulong RANK_5 = 0x000000FF00000000;
const ulong RANK_6 = 0x0000FF0000000000;
const ulong RANK_7 = 0x00FF000000000000;
const ulong RANK_8 = 0xFF00000000000000;

// Move flags (stored in bits 24..27 of 32-bit Move)
const uint FLAG_QUIET       = 0;
const uint FLAG_DOUBLE_PUSH = 1;
const uint FLAG_EP          = 2;
const uint FLAG_CASTLE      = 4;
const uint FLAG_CAPTURE     = 8;

const uint MOVE_NONE = 0;

// Search constants
const int MAX_PLY    = 64;
const int INF_SCORE  = 32000;
const int MATE_SCORE = 30000;
const int MATE_BOUND = 29000;

struct MoveList {
    uint[256] moves;
    int[256] scores;
    int count;
}

// Low-level memory intrinsics required under --use-stdlib=no with -mcpu=mvp
fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) @export("memmove") {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) {
            d[i] = s[i];
        }
    } else if (d > s) {
        for (usz i = n; i > 0; i--) {
            d[i - 1] = s[i - 1];
        }
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

// Piece / square helpers
fn int make_piece(int color, int pt) @inline {
    return color * 6 + pt;
}

fn int piece_type(int pc) @inline {
    return pc >= 6 ? pc - 6 : pc;
}

fn int piece_color(int pc) @inline {
    return pc >= 6 ? BLACK : WHITE;
}

fn int sq_file(int sq) @inline {
    return sq & 7;
}

fn int sq_rank(int sq) @inline {
    return sq >> 3;
}

fn int make_sq(int file, int rank) @inline {
    return (rank << 3) | file;
}

fn int flip_sq(int sq) @inline {
    return sq ^ 56;
}

fn ulong sq_bb(int sq) @inline {
    return (ulong)1 << (ulong)sq;
}

// Bitboard population count (LLVM LoopIdiomRecognize lowers to Wasm1 MVP i64.popcnt)
fn int popcnt64(ulong x) @inline {
    int c = 0;
    while (x != 0) {
        x &= x - 1;
        c++;
    }
    return c;
}

// LSB index (0..63) via branchless popcnt of trailing-zero mask (LLVM lowers to Wasm1 MVP i64.ctz / i64.popcnt)
fn int lsb_index(ulong b) @inline {
    return popcnt64((b & (0 - b)) - 1);
}

fn int pop_lsb(ulong* b) @inline {
    ulong v = *b;
    int sq = lsb_index(v);
    *b = v & (v - 1);
    return sq;
}

// 32-bit packed Move encoding:
// [0..5]   from (0..63)
// [6..11]  to (0..63)
// [12..15] piece (0..11)
// [16..19] captured (0..12, NO_PIECE=12)
// [20..23] promo (0..12, NO_PIECE=12)
// [24..27] flags
fn uint encode_move(int from, int to, int piece, int captured, int promo, uint flags) @inline {
    return ((uint)from)
         | ((uint)to << 6)
         | ((uint)piece << 12)
         | ((uint)captured << 16)
         | ((uint)promo << 20)
         | (flags << 24);
}

fn int move_from(uint m) @inline { return (int)(m & 63); }
fn int move_to(uint m) @inline { return (int)((m >> 6) & 63); }
fn int move_piece(uint m) @inline { return (int)((m >> 12) & 15); }
fn int move_captured(uint m) @inline { return (int)((m >> 16) & 15); }
fn int move_promo(uint m) @inline { return (int)((m >> 20) & 15); }
fn uint move_flags(uint m) @inline { return (m >> 24) & 15; }
fn bool move_is_capture(uint m) @inline { return ((m >> 24) & FLAG_CAPTURE) != 0; }
fn bool move_is_promo(uint m) @inline { return move_promo(m) != NO_PIECE; }
fn bool move_is_ep(uint m) @inline { return ((m >> 24) & FLAG_EP) != 0; }
fn bool move_is_castle(uint m) @inline { return ((m >> 24) & FLAG_CASTLE) != 0; }
fn bool move_is_double_push(uint m) @inline { return ((m >> 24) & FLAG_DOUBLE_PUSH) != 0; }

// Deterministic SplitMix64 PRNG
fn ulong splitmix64_next(ulong* state) {
    *state += 0x9E3779B97F4A7C15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

// 64-bit FNV-1a + Murmur3 finalizer mixing for deterministic checksums
const ulong FNV_OFFSET = 0xCBF29CE484222325;

fn ulong fnv1a_mix_u64(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001B3;
    h ^= h >> 33;
    h *= 0xFF51AFD7ED558CCD;
    h ^= h >> 33;
    return h;
}
