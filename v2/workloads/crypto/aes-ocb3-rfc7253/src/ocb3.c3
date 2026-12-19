module ocb3;

import aes;

alias BlockFn = fn void(aes::Aes128Key*, char*, char*);

struct Ocb3Ctx {
    aes::Aes128Key aes_key;
    char[16] l_star;
    char[16] l_dollar;
    char[16][24] l; // L[0..23] for Gray-code ntz offsets
    BlockFn enc_fn;
    BlockFn dec_fn;
}

extern fn void* memcpy(void* dst, void* src, usz n);
extern fn void* memset(void* dst, int c, usz n);

fn void ocb_double(char* out, char* inp) @inline {
    char msb = (inp[0] >> 7) & 1;
    for (int i = 0; i < 15; i++) {
        out[i] = (char)((inp[i] << 1) | ((inp[i + 1] >> 7) & 1));
    }
    out[15] = (char)((inp[15] << 1) ^ (msb * 0x87));
}

fn uint ntz(uint x) @inline {
    uint c = 0;
    while ((x & 1) == 0) {
        x >>= 1;
        c++;
    }
    return c;
}

fn void xor_block(char* dst, char* a, char* b) @inline {
    char[<16>]* dv = (char[<16>]*)dst;
    char[<16>]* av = (char[<16>]*)a;
    char[<16>]* bv = (char[<16>]*)b;
    *dv = *av ^ *bv;
}

fn void xor_block_inplace(char* dst, char* src) @inline {
    char[<16>]* dv = (char[<16>]*)dst;
    char[<16>]* sv = (char[<16>]*)src;
    *dv = *dv ^ *sv;
}

fn void ocb3_init(Ocb3Ctx* ctx, char* key, BlockFn enc, BlockFn dec) {
    aes::aes128_init(&ctx.aes_key, key);
    ctx.enc_fn = enc;
    ctx.dec_fn = dec;

    char[16] zero;
    memset(&zero[0], 0, 16);

    ctx.enc_fn(&ctx.aes_key, &zero[0], &ctx.l_star[0]);
    ocb_double(&ctx.l_dollar[0], &ctx.l_star[0]);
    ocb_double(&ctx.l[0][0], &ctx.l_dollar[0]);
    for (int i = 1; i < 24; i++) {
        ocb_double(&ctx.l[i][0], &ctx.l[i - 1][0]);
    }
}

fn void ocb3_init_offset(Ocb3Ctx* ctx, char* nonce, usz nonce_len, char* offset_out) {
    // RFC 7253 Section 4.2: TAGLEN = 128 -> TAGLEN mod 128 == 0
    char[16] nbuf;
    memset(&nbuf[0], 0, 16);
    usz pad = 16 - nonce_len;
    memcpy(&nbuf[pad], nonce, nonce_len);
    nbuf[0] |= 0; // (TAGLEN mod 128) << 1 == 0
    nbuf[pad - 1] |= 0x01;

    uint bottom = (uint)(nbuf[15] & 0x3f);
    nbuf[15] &= 0xc0;

    char[16] ktop;
    ctx.enc_fn(&ctx.aes_key, &nbuf[0], &ktop[0]);

    char[24] stretch;
    memcpy(&stretch[0], &ktop[0], 16);
    for (int i = 0; i < 8; i++) {
        stretch[16 + i] = ktop[i] ^ ktop[i + 1];
    }

    uint byte_shift = bottom >> 3;
    uint bit_shift = bottom & 7;
    if (bit_shift == 0) {
        memcpy(offset_out, &stretch[byte_shift], 16);
    } else {
        for (uint i = 0; i < 16; i++) {
            offset_out[i] = (char)((stretch[byte_shift + i] << bit_shift) | (stretch[byte_shift + i + 1] >> (8 - bit_shift)));
        }
    }
}

fn void ocb3_hash_ad(Ocb3Ctx* ctx, char* ad, usz ad_len, char* sum_out) {
    char[16] offset;
    char[16] tmp;
    char[16] enc;
    memset(sum_out, 0, 16);
    memset(&offset[0], 0, 16);

    usz m = ad_len >> 4;
    for (usz i = 1; i <= m; i++) {
        uint z = ntz((uint)i);
        xor_block_inplace(&offset[0], &ctx.l[z][0]);
        xor_block(&tmp[0], &ad[(i - 1) * 16], &offset[0]);
        ctx.enc_fn(&ctx.aes_key, &tmp[0], &enc[0]);
        xor_block_inplace(sum_out, &enc[0]);
    }

    usz rem = ad_len & 15;
    if (rem > 0) {
        xor_block_inplace(&offset[0], &ctx.l_star[0]);
        memset(&tmp[0], 0, 16);
        memcpy(&tmp[0], &ad[m * 16], rem);
        tmp[rem] = 0x80;
        xor_block_inplace(&tmp[0], &offset[0]);
        ctx.enc_fn(&ctx.aes_key, &tmp[0], &enc[0]);
        xor_block_inplace(sum_out, &enc[0]);
    }
}

// 4-block parallel v128 XOR mixer for bulk AES-OCB3 encryption
fn void ocb3_encrypt(
    Ocb3Ctx* ctx,
    char* nonce, usz nonce_len,
    char* ad, usz ad_len,
    char* pt, usz pt_len,
    char* ct, char* tag_out
) {
    char[16] offset;
    char[16] checksum;
    ocb3_init_offset(ctx, nonce, nonce_len, &offset[0]);
    memset(&checksum[0], 0, 16);

    usz m = pt_len >> 4;
    usz i = 1;

    // 4-block SIMD128 unrolled single-pass loop
    char[16][4] off4;
    char[16][4] blk4;
    char[16][4] enc4;
    while (i + 3 <= m) {
        for (int k = 0; k < 4; k++) {
            uint z = ntz((uint)(i + (usz)k));
            xor_block_inplace(&offset[0], &ctx.l[z][0]);
            memcpy(&off4[k][0], &offset[0], 16);
        }

        // 4-block v128 XOR pre-whitening + checksum accumulation
        char[<16>]* p0 = (char[<16>]*)&pt[(i - 1) * 16];
        char[<16>]* p1 = (char[<16>]*)&pt[i * 16];
        char[<16>]* p2 = (char[<16>]*)&pt[(i + 1) * 16];
        char[<16>]* p3 = (char[<16>]*)&pt[(i + 2) * 16];

        char[<16>]* ck = (char[<16>]*)&checksum[0];
        *ck = *ck ^ (*p0 ^ *p1 ^ *p2 ^ *p3);

        *(char[<16>]*)&blk4[0][0] = *p0 ^ *(char[<16>]*)&off4[0][0];
        *(char[<16>]*)&blk4[1][0] = *p1 ^ *(char[<16>]*)&off4[1][0];
        *(char[<16>]*)&blk4[2][0] = *p2 ^ *(char[<16>]*)&off4[2][0];
        *(char[<16>]*)&blk4[3][0] = *p3 ^ *(char[<16>]*)&off4[3][0];

        ctx.enc_fn(&ctx.aes_key, &blk4[0][0], &enc4[0][0]);
        ctx.enc_fn(&ctx.aes_key, &blk4[1][0], &enc4[1][0]);
        ctx.enc_fn(&ctx.aes_key, &blk4[2][0], &enc4[2][0]);
        ctx.enc_fn(&ctx.aes_key, &blk4[3][0], &enc4[3][0]);

        *(char[<16>]*)&ct[(i - 1) * 16] = *(char[<16>]*)&enc4[0][0] ^ *(char[<16>]*)&off4[0][0];
        *(char[<16>]*)&ct[i * 16]       = *(char[<16>]*)&enc4[1][0] ^ *(char[<16>]*)&off4[1][0];
        *(char[<16>]*)&ct[(i + 1) * 16] = *(char[<16>]*)&enc4[2][0] ^ *(char[<16>]*)&off4[2][0];
        *(char[<16>]*)&ct[(i + 2) * 16] = *(char[<16>]*)&enc4[3][0] ^ *(char[<16>]*)&off4[3][0];

        i += 4;
    }

    char[16] tmp;
    char[16] enc;
    while (i <= m) {
        uint z = ntz((uint)i);
        xor_block_inplace(&offset[0], &ctx.l[z][0]);
        char* p = &pt[(i - 1) * 16];
        xor_block(&tmp[0], p, &offset[0]);
        ctx.enc_fn(&ctx.aes_key, &tmp[0], &enc[0]);
        xor_block(&ct[(i - 1) * 16], &enc[0], &offset[0]);
        xor_block_inplace(&checksum[0], p);
        i++;
    }

    usz rem = pt_len & 15;
    if (rem > 0) {
        xor_block_inplace(&offset[0], &ctx.l_star[0]);
        char[16] pad;
        ctx.enc_fn(&ctx.aes_key, &offset[0], &pad[0]);
        usz base = m * 16;
        for (usz k = 0; k < rem; k++) {
            ct[base + k] = pt[base + k] ^ pad[k];
        }
        memset(&tmp[0], 0, 16);
        memcpy(&tmp[0], &pt[base], rem);
        tmp[rem] = 0x80;
        xor_block_inplace(&checksum[0], &tmp[0]);
    }

    // Tag = ENCIPHER(K, Checksum ^ Offset ^ L_$) ^ HASH(K, A)
    xor_block(&tmp[0], &checksum[0], &offset[0]);
    xor_block_inplace(&tmp[0], &ctx.l_dollar[0]);
    ctx.enc_fn(&ctx.aes_key, &tmp[0], tag_out);

    char[16] ad_hash;
    ocb3_hash_ad(ctx, ad, ad_len, &ad_hash[0]);
    xor_block_inplace(tag_out, &ad_hash[0]);
}

fn int ocb3_decrypt(
    Ocb3Ctx* ctx,
    char* nonce, usz nonce_len,
    char* ad, usz ad_len,
    char* ct, usz ct_len,
    char* tag_in, char* pt_out
) {
    char[16] offset;
    char[16] checksum;
    ocb3_init_offset(ctx, nonce, nonce_len, &offset[0]);
    memset(&checksum[0], 0, 16);

    usz m = ct_len >> 4;
    usz i = 1;

    char[16][4] off4;
    char[16][4] blk4;
    char[16][4] dec4;
    while (i + 3 <= m) {
        for (int k = 0; k < 4; k++) {
            uint z = ntz((uint)(i + (usz)k));
            xor_block_inplace(&offset[0], &ctx.l[z][0]);
            memcpy(&off4[k][0], &offset[0], 16);
        }

        *(char[<16>]*)&blk4[0][0] = *(char[<16>]*)&ct[(i - 1) * 16] ^ *(char[<16>]*)&off4[0][0];
        *(char[<16>]*)&blk4[1][0] = *(char[<16>]*)&ct[i * 16]       ^ *(char[<16>]*)&off4[1][0];
        *(char[<16>]*)&blk4[2][0] = *(char[<16>]*)&ct[(i + 1) * 16] ^ *(char[<16>]*)&off4[2][0];
        *(char[<16>]*)&blk4[3][0] = *(char[<16>]*)&ct[(i + 2) * 16] ^ *(char[<16>]*)&off4[3][0];

        ctx.dec_fn(&ctx.aes_key, &blk4[0][0], &dec4[0][0]);
        ctx.dec_fn(&ctx.aes_key, &blk4[1][0], &dec4[1][0]);
        ctx.dec_fn(&ctx.aes_key, &blk4[2][0], &dec4[2][0]);
        ctx.dec_fn(&ctx.aes_key, &blk4[3][0], &dec4[3][0]);

        char[<16>] p0 = *(char[<16>]*)&dec4[0][0] ^ *(char[<16>]*)&off4[0][0];
        char[<16>] p1 = *(char[<16>]*)&dec4[1][0] ^ *(char[<16>]*)&off4[1][0];
        char[<16>] p2 = *(char[<16>]*)&dec4[2][0] ^ *(char[<16>]*)&off4[2][0];
        char[<16>] p3 = *(char[<16>]*)&dec4[3][0] ^ *(char[<16>]*)&off4[3][0];

        *(char[<16>]*)&pt_out[(i - 1) * 16] = p0;
        *(char[<16>]*)&pt_out[i * 16]       = p1;
        *(char[<16>]*)&pt_out[(i + 1) * 16] = p2;
        *(char[<16>]*)&pt_out[(i + 2) * 16] = p3;

        char[<16>]* ck = (char[<16>]*)&checksum[0];
        *ck = *ck ^ (p0 ^ p1 ^ p2 ^ p3);
        i += 4;
    }

    char[16] tmp;
    char[16] dec;
    while (i <= m) {
        uint z = ntz((uint)i);
        xor_block_inplace(&offset[0], &ctx.l[z][0]);
        xor_block(&tmp[0], &ct[(i - 1) * 16], &offset[0]);
        ctx.dec_fn(&ctx.aes_key, &tmp[0], &dec[0]);
        char* p = &pt_out[(i - 1) * 16];
        xor_block(p, &dec[0], &offset[0]);
        xor_block_inplace(&checksum[0], p);
        i++;
    }

    usz rem = ct_len & 15;
    if (rem > 0) {
        xor_block_inplace(&offset[0], &ctx.l_star[0]);
        char[16] pad;
        ctx.enc_fn(&ctx.aes_key, &offset[0], &pad[0]);
        usz base = m * 16;
        for (usz k = 0; k < rem; k++) {
            pt_out[base + k] = ct[base + k] ^ pad[k];
        }
        memset(&tmp[0], 0, 16);
        memcpy(&tmp[0], &pt_out[base], rem);
        tmp[rem] = 0x80;
        xor_block_inplace(&checksum[0], &tmp[0]);
    }

    char[16] expected_tag;
    xor_block(&tmp[0], &checksum[0], &offset[0]);
    xor_block_inplace(&tmp[0], &ctx.l_dollar[0]);
    ctx.enc_fn(&ctx.aes_key, &tmp[0], &expected_tag[0]);

    char[16] ad_hash;
    ocb3_hash_ad(ctx, ad, ad_len, &ad_hash[0]);
    xor_block_inplace(&expected_tag[0], &ad_hash[0]);

    char diff = 0;
    for (int k = 0; k < 16; k++) {
        diff |= expected_tag[k] ^ tag_in[k];
    }
    return diff == 0 ? 1 : 0;
}
