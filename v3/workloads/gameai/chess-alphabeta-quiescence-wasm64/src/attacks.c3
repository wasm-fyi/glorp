module attacks;
import types;

const uint ROOK_TABLE_SIZE   = 102400;
const uint BISHOP_TABLE_SIZE = 5248;

// Precomputed leaper and pawn attack tables
ulong[64]  g_king_attacks;
ulong[64]  g_knight_attacks;
ulong[128] g_pawn_attacks; // indexed by (color << 6) | sq

// Fancy Magic Bitboard tables for Rooks and Bishops
ulong[64] g_rook_masks;
uint[64]  g_rook_shifts;
uint[64]  g_rook_offsets;
ulong[ROOK_TABLE_SIZE] g_rook_table;

ulong[64] g_bishop_masks;
uint[64]  g_bishop_shifts;
uint[64]  g_bishop_offsets;
ulong[BISHOP_TABLE_SIZE] g_bishop_table;

// Collision-verification scratch buffer (max 2^12 = 4096 entries per square)
char[4096] g_magic_used;

// Verified 64-bit magic multipliers (a1=0 .. h8=63 LERF mapping)
const ulong[64] ROOK_MAGICS = {
    0x0080001020400080, 0x0040001000200040, 0x0080081000200080, 0x0080040800100080,
    0x0080020400080080, 0x0080010200040080, 0x0080008001000200, 0x0080002040800100,
    0x0000800020400080, 0x0000400020005000, 0x0000801000200080, 0x0000800800100080,
    0x0000800400080080, 0x0000800200040080, 0x0000800100020080, 0x0000800040800100,
    0x0000208000400080, 0x0000404000201000, 0x0000808010002000, 0x0000808008001000,
    0x0000808004000800, 0x0000808002000400, 0x0000010100020004, 0x0000020000408104,
    0x0000208080004000, 0x0000200040005000, 0x0000100080200080, 0x0000080080100080,
    0x0000040080080080, 0x0000020080040080, 0x0000010080800200, 0x0000800080004100,
    0x0000204000800080, 0x0000200040401000, 0x0000100080802000, 0x0000080080801000,
    0x0000040080800800, 0x0000020080800400, 0x0000020001010004, 0x0000800040800100,
    0x0000204000808000, 0x0000200040008080, 0x0000100020008080, 0x0000080010008080,
    0x0000040008008080, 0x0000020004008080, 0x0000010002008080, 0x0000004081020004,
    0x0000204000800080, 0x0000200040008080, 0x0000100020008080, 0x0000080010008080,
    0x0000040008008080, 0x0000020004008080, 0x0000800100020080, 0x0000800041000080,
    0x00FFFCDDFCED714A, 0x007FFCDDFCED714A, 0x003FFFCDFFD88096, 0x0000040810002101,
    0x0001000204080011, 0x0001000204000801, 0x0001000082000401, 0x0001FFFAABFAD1A2
};

const ulong[64] BISHOP_MAGICS = {
    0x0002020202020200, 0x0002020202020000, 0x0004010202000000, 0x0004040080000000,
    0x0001104000000000, 0x0000821040000000, 0x0000410410400000, 0x0000104104104000,
    0x0000040404040400, 0x0000020202020200, 0x0000040102020000, 0x0000040400800000,
    0x0000011040000000, 0x0000008210400000, 0x0000004104104000, 0x0000002082082000,
    0x0004000808080800, 0x0002000404040400, 0x0001000202020200, 0x0000800802004000,
    0x0000800400A00000, 0x0000200100884000, 0x0000400082082000, 0x0000200041041000,
    0x0002080010101000, 0x0001040008080800, 0x0000208004010400, 0x0000404004010200,
    0x0000840000802000, 0x0000404002011000, 0x0000808001041000, 0x0000404000820800,
    0x0001041000202000, 0x0000820800101000, 0x0000104400080800, 0x0000020080080080,
    0x0000404040040100, 0x0000808100020100, 0x0001010100020800, 0x0000808080010400,
    0x0000820820004000, 0x0000410410002000, 0x0000082088001000, 0x0000002011000800,
    0x0000080100400400, 0x0001010101000200, 0x0002020202000400, 0x0001010101000200,
    0x0000410410400000, 0x0000208208200000, 0x0000002084100000, 0x0000000020880000,
    0x0000001002020000, 0x0000040408020000, 0x0004040404040000, 0x0002020202020000,
    0x0000104104104000, 0x0000002082082000, 0x0000000020841000, 0x0000000000208800,
    0x0000000010020200, 0x0000000404080200, 0x0000040404040400, 0x0002020202020200
};

fn ulong compute_rook_mask(int sq) {
    ulong mask = 0;
    int r = sq >> 3;
    int f = sq & 7;
    for (int r2 = r + 1; r2 <= 6; r2++) mask |= (ulong)1 << (ulong)((r2 << 3) | f);
    for (int r2 = r - 1; r2 >= 1; r2--) mask |= (ulong)1 << (ulong)((r2 << 3) | f);
    for (int f2 = f + 1; f2 <= 6; f2++) mask |= (ulong)1 << (ulong)((r << 3) | f2);
    for (int f2 = f - 1; f2 >= 1; f2--) mask |= (ulong)1 << (ulong)((r << 3) | f2);
    return mask;
}

fn ulong compute_bishop_mask(int sq) {
    ulong mask = 0;
    int r = sq >> 3;
    int f = sq & 7;
    int r2 = r + 1; int f2 = f + 1;
    while (r2 <= 6 && f2 <= 6) { mask |= (ulong)1 << (ulong)((r2 << 3) | f2); r2++; f2++; }
    r2 = r + 1; f2 = f - 1;
    while (r2 <= 6 && f2 >= 1) { mask |= (ulong)1 << (ulong)((r2 << 3) | f2); r2++; f2--; }
    r2 = r - 1; f2 = f + 1;
    while (r2 >= 1 && f2 <= 6) { mask |= (ulong)1 << (ulong)((r2 << 3) | f2); r2--; f2++; }
    r2 = r - 1; f2 = f - 1;
    while (r2 >= 1 && f2 >= 1) { mask |= (ulong)1 << (ulong)((r2 << 3) | f2); r2--; f2--; }
    return mask;
}

fn ulong rook_attacks_slow(int sq, ulong occ) {
    ulong atk = 0;
    int r = sq >> 3;
    int f = sq & 7;
    for (int r2 = r + 1; r2 <= 7; r2++) {
        ulong b = (ulong)1 << (ulong)((r2 << 3) | f);
        atk |= b;
        if ((occ & b) != 0) break;
    }
    for (int r2 = r - 1; r2 >= 0; r2--) {
        ulong b = (ulong)1 << (ulong)((r2 << 3) | f);
        atk |= b;
        if ((occ & b) != 0) break;
    }
    for (int f2 = f + 1; f2 <= 7; f2++) {
        ulong b = (ulong)1 << (ulong)((r << 3) | f2);
        atk |= b;
        if ((occ & b) != 0) break;
    }
    for (int f2 = f - 1; f2 >= 0; f2--) {
        ulong b = (ulong)1 << (ulong)((r << 3) | f2);
        atk |= b;
        if ((occ & b) != 0) break;
    }
    return atk;
}

fn ulong bishop_attacks_slow(int sq, ulong occ) {
    ulong atk = 0;
    int r = sq >> 3;
    int f = sq & 7;
    int r2 = r + 1; int f2 = f + 1;
    while (r2 <= 7 && f2 <= 7) {
        ulong b = (ulong)1 << (ulong)((r2 << 3) | f2);
        atk |= b;
        if ((occ & b) != 0) break;
        r2++; f2++;
    }
    r2 = r + 1; f2 = f - 1;
    while (r2 <= 7 && f2 >= 0) {
        ulong b = (ulong)1 << (ulong)((r2 << 3) | f2);
        atk |= b;
        if ((occ & b) != 0) break;
        r2++; f2--;
    }
    r2 = r - 1; f2 = f + 1;
    while (r2 >= 0 && f2 <= 7) {
        ulong b = (ulong)1 << (ulong)((r2 << 3) | f2);
        atk |= b;
        if ((occ & b) != 0) break;
        r2--; f2++;
    }
    r2 = r - 1; f2 = f - 1;
    while (r2 >= 0 && f2 >= 0) {
        ulong b = (ulong)1 << (ulong)((r2 << 3) | f2);
        atk |= b;
        if ((occ & b) != 0) break;
        r2--; f2--;
    }
    return atk;
}

fn bool init_attacks() {
    // 1. King, Knight, and Pawn attack bitboards
    for (int sq = 0; sq < 64; sq++) {
        ulong b = (ulong)1 << (ulong)sq;

        // King
        ulong k = ((b << 8) | (b >> 8));
        ulong kl = (b & types::NOT_FILE_A);
        ulong kr = (b & types::NOT_FILE_H);
        k |= (kl >> 1) | (kl << 7) | (kl >> 9);
        k |= (kr << 1) | (kr << 9) | (kr >> 7);
        g_king_attacks[sq] = k;

        // Knight
        ulong n = 0;
        n |= (b & types::NOT_FILE_A) << 15;
        n |= (b & types::NOT_FILE_H) << 17;
        n |= (b & types::NOT_FILE_AB) << 6;
        n |= (b & types::NOT_FILE_GH) << 10;
        n |= (b & types::NOT_FILE_A) >> 17;
        n |= (b & types::NOT_FILE_H) >> 15;
        n |= (b & types::NOT_FILE_AB) >> 10;
        n |= (b & types::NOT_FILE_GH) >> 6;
        g_knight_attacks[sq] = n;

        // White pawns attack north-west (+7) and north-east (+9)
        g_pawn_attacks[sq] = ((b & types::NOT_FILE_A) << 7) | ((b & types::NOT_FILE_H) << 9);
        // Black pawns attack south-west (-9) and south-east (-7)
        g_pawn_attacks[64 + sq] = ((b & types::NOT_FILE_A) >> 9) | ((b & types::NOT_FILE_H) >> 7);
    }

    // 2. Populate and strictly verify Rook Magic Bitboard table
    uint rook_off = 0;
    for (int sq = 0; sq < 64; sq++) {
        ulong mask = compute_rook_mask(sq);
        int bits = types::popcnt64(mask);
        uint entries = (uint)1 << (uint)bits;
        uint shift = (uint)(64 - bits);
        ulong magic = ROOK_MAGICS[sq];

        g_rook_masks[sq] = mask;
        g_rook_shifts[sq] = shift;
        g_rook_offsets[sq] = rook_off;

        if (rook_off + entries > ROOK_TABLE_SIZE) return false;
        types::memset(&g_magic_used[0], 0, (usz)entries);

        // Carry-Rippler enumeration over all occupancy subsets of mask
        ulong occ = 0;
        while (true) {
            ulong atk = rook_attacks_slow(sq, occ);
            uint local_idx = (uint)((occ * magic) >> shift);
            if (local_idx >= entries) return false;
            if (g_magic_used[local_idx] != 0 && g_rook_table[rook_off + local_idx] != atk) {
                return false;
            }
            g_magic_used[local_idx] = 1;
            g_rook_table[rook_off + local_idx] = atk;

            occ = (occ - mask) & mask;
            if (occ == 0) break;
        }
        rook_off += entries;
    }
    if (rook_off != ROOK_TABLE_SIZE) return false;

    // 3. Populate and strictly verify Bishop Magic Bitboard table
    uint bishop_off = 0;
    for (int sq = 0; sq < 64; sq++) {
        ulong mask = compute_bishop_mask(sq);
        int bits = types::popcnt64(mask);
        uint entries = (uint)1 << (uint)bits;
        uint shift = (uint)(64 - bits);
        ulong magic = BISHOP_MAGICS[sq];

        g_bishop_masks[sq] = mask;
        g_bishop_shifts[sq] = shift;
        g_bishop_offsets[sq] = bishop_off;

        if (bishop_off + entries > BISHOP_TABLE_SIZE) return false;
        types::memset(&g_magic_used[0], 0, (usz)entries);

        ulong occ = 0;
        while (true) {
            ulong atk = bishop_attacks_slow(sq, occ);
            uint local_idx = (uint)((occ * magic) >> shift);
            if (local_idx >= entries) return false;
            if (g_magic_used[local_idx] != 0 && g_bishop_table[bishop_off + local_idx] != atk) {
                return false;
            }
            g_magic_used[local_idx] = 1;
            g_bishop_table[bishop_off + local_idx] = atk;

            occ = (occ - mask) & mask;
            if (occ == 0) break;
        }
        bishop_off += entries;
    }
    if (bishop_off != BISHOP_TABLE_SIZE) return false;

    return true;
}

fn ulong pawn_attacks(int color, int sq) @inline {
    return g_pawn_attacks[(color << 6) | sq];
}

fn ulong rook_attacks(int sq, ulong occ) @inline {
    uint idx = g_rook_offsets[sq] + (uint)(((occ & g_rook_masks[sq]) * ROOK_MAGICS[sq]) >> g_rook_shifts[sq]);
    return g_rook_table[idx];
}

fn ulong bishop_attacks(int sq, ulong occ) @inline {
    uint idx = g_bishop_offsets[sq] + (uint)(((occ & g_bishop_masks[sq]) * BISHOP_MAGICS[sq]) >> g_bishop_shifts[sq]);
    return g_bishop_table[idx];
}

fn ulong queen_attacks(int sq, ulong occ) @inline {
    return rook_attacks(sq, occ) | bishop_attacks(sq, occ);
}
