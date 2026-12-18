module blamka;
import blake2b;

@nogc nothrow:

struct Block {
    ulong[128] v;
}

pragma(inline, true)
ulong f_blamka(ulong x, ulong y) {
    ulong xl = cast(ulong)cast(uint)x;
    ulong yl = cast(ulong)cast(uint)y;
    return x + y + 2UL * (xl * yl);
}

pragma(inline, true)
void g_blamka(ulong* v, size_t a, size_t b, size_t c, size_t d) {
    v[a] = f_blamka(v[a], v[b]);
    v[d] = rotr64(v[d] ^ v[a], 32);
    v[c] = f_blamka(v[c], v[d]);
    v[b] = rotr64(v[b] ^ v[c], 24);
    v[a] = f_blamka(v[a], v[b]);
    v[d] = rotr64(v[d] ^ v[a], 16);
    v[c] = f_blamka(v[c], v[d]);
    v[b] = rotr64(v[b] ^ v[c], 63);
}

private void blamka_p(
    ulong* v0,  ulong* v1,  ulong* v2,  ulong* v3,
    ulong* v4,  ulong* v5,  ulong* v6,  ulong* v7,
    ulong* v8,  ulong* v9,  ulong* v10, ulong* v11,
    ulong* v12, ulong* v13, ulong* v14, ulong* v15
) {
    ulong[16] s = [
        *v0, *v1, *v2,  *v3,  *v4,  *v5,  *v6,  *v7,
        *v8, *v9, *v10, *v11, *v12, *v13, *v14, *v15
    ];

    g_blamka(&s[0], 0, 4,  8, 12);
    g_blamka(&s[0], 1, 5,  9, 13);
    g_blamka(&s[0], 2, 6, 10, 14);
    g_blamka(&s[0], 3, 7, 11, 15);

    g_blamka(&s[0], 0, 5, 10, 15);
    g_blamka(&s[0], 1, 6, 11, 12);
    g_blamka(&s[0], 2, 7,  8, 13);
    g_blamka(&s[0], 3, 4,  9, 14);

    *v0  = s[0];  *v1  = s[1];  *v2  = s[2];  *v3  = s[3];
    *v4  = s[4];  *v5  = s[5];  *v6  = s[6];  *v7  = s[7];
    *v8  = s[8];  *v9  = s[9];  *v10 = s[10]; *v11 = s[11];
    *v12 = s[12]; *v13 = s[13]; *v14 = s[14]; *v15 = s[15];
}

void fill_block(const(Block)* prev_block, const(Block)* ref_block, Block* next_block, bool with_xor) {
    Block block_r;
    Block block_tmp;

    for (size_t i = 0; i < 128; i++) {
        ulong val = prev_block.v[i] ^ ref_block.v[i];
        block_r.v[i] = val;
        block_tmp.v[i] = val;
    }

    if (with_xor) {
        for (size_t i = 0; i < 128; i++) {
            block_tmp.v[i] ^= next_block.v[i];
        }
    }

    // 8 rows of 16 64-bit words
    for (size_t i = 0; i < 8; i++) {
        size_t r = 16 * i;
        blamka_p(
            &block_r.v[r + 0],  &block_r.v[r + 1],  &block_r.v[r + 2],  &block_r.v[r + 3],
            &block_r.v[r + 4],  &block_r.v[r + 5],  &block_r.v[r + 6],  &block_r.v[r + 7],
            &block_r.v[r + 8],  &block_r.v[r + 9],  &block_r.v[r + 10], &block_r.v[r + 11],
            &block_r.v[r + 12], &block_r.v[r + 13], &block_r.v[r + 14], &block_r.v[r + 15]
        );
    }

    // 8 columns of 8 pairs
    for (size_t i = 0; i < 8; i++) {
        size_t c = 2 * i;
        blamka_p(
            &block_r.v[c + 0],   &block_r.v[c + 1],
            &block_r.v[c + 16],  &block_r.v[c + 17],
            &block_r.v[c + 32],  &block_r.v[c + 33],
            &block_r.v[c + 48],  &block_r.v[c + 49],
            &block_r.v[c + 64],  &block_r.v[c + 65],
            &block_r.v[c + 80],  &block_r.v[c + 81],
            &block_r.v[c + 96],  &block_r.v[c + 97],
            &block_r.v[c + 112], &block_r.v[c + 113]
        );
    }

    for (size_t i = 0; i < 128; i++) {
        next_block.v[i] = block_tmp.v[i] ^ block_r.v[i];
    }
}
