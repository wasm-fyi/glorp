module cmac;
import aes;

fn void gf128_dbl(char* out, char* inp) {
    char carry = (inp[0] >> 7) & 1;
    for (usz i = 0; i < 15; i++) {
        out[i] = (inp[i] << 1) | ((inp[i + 1] >> 7) & 1);
    }
    out[15] = (inp[15] << 1) ^ (carry * 0x87);
}

fn void xor_block(char* dst, char* a, char* b) @inline {
    for (usz i = 0; i < 16; i++) {
        dst[i] = a[i] ^ b[i];
    }
}

fn void aes128_cmac(Aes128Ctx* ctx, char* msg, usz len, char* tag) {
    char[16] zero;
    char[16] l_blk;
    char[16] k1;
    char[16] k2;
    for (usz i = 0; i < 16; i++) zero[i] = 0;

    aes::aes128_encrypt_block(ctx, &zero[0], &l_blk[0]);
    gf128_dbl(&k1[0], &l_blk[0]);
    gf128_dbl(&k2[0], &k1[0]);

    usz n_blocks = (len + 15) / 16;
    bool complete = (len > 0) && ((len & 15) == 0);
    if (n_blocks == 0) {
        n_blocks = 1;
        complete = false;
    }

    char[16] last;
    usz last_off = (n_blocks - 1) * 16;
    if (complete) {
        xor_block(&last[0], msg + last_off, &k1[0]);
    } else {
        char[16] padded;
        usz rem = len - last_off;
        for (usz i = 0; i < 16; i++) padded[i] = 0;
        for (usz i = 0; i < rem; i++) padded[i] = msg[last_off + i];
        padded[rem] = 0x80;
        xor_block(&last[0], &padded[0], &k2[0]);
    }

    char[16] x;
    char[16] y;
    for (usz i = 0; i < 16; i++) x[i] = 0;

    for (usz b = 0; b + 1 < n_blocks; b++) {
        xor_block(&y[0], &x[0], msg + b * 16);
        aes::aes128_encrypt_block(ctx, &y[0], &x[0]);
    }
    xor_block(&y[0], &x[0], &last[0]);
    aes::aes128_encrypt_block(ctx, &y[0], tag);
}
