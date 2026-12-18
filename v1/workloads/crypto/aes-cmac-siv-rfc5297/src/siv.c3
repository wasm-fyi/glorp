module siv;
import aes;
import cmac;

struct SivCtx {
    Aes128Ctx mac_ctx;
    Aes128Ctx enc_ctx;
}

fn void siv_init(SivCtx* ctx, char* key32) {
    aes::aes128_init(&ctx.mac_ctx, key32);
    aes::aes128_init(&ctx.enc_ctx, key32 + 16);
}

fn void s2v(
    Aes128Ctx* mac_ctx,
    char** ad_ptrs,
    usz* ad_lens,
    usz num_ad,
    char* pt,
    usz pt_len,
    char* v_out
) {
    char[16] d;
    char[16] tmp;
    char[16] zero;
    for (usz i = 0; i < 16; i++) zero[i] = 0;

    cmac::aes128_cmac(mac_ctx, &zero[0], 16, &d[0]);

    for (usz i = 0; i < num_ad; i++) {
        cmac::gf128_dbl(&d[0], &d[0]);
        cmac::aes128_cmac(mac_ctx, ad_ptrs[i], ad_lens[i], &tmp[0]);
        cmac::xor_block(&d[0], &d[0], &tmp[0]);
    }

    if (pt_len >= 16) {
        char[2048] buf;
        usz clamped = pt_len <= 2048 ? pt_len : 2048;
        for (usz i = 0; i < clamped; i++) buf[i] = pt[i];
        usz off = clamped - 16;
        for (usz i = 0; i < 16; i++) {
            buf[off + i] ^= d[i];
        }
        cmac::aes128_cmac(mac_ctx, &buf[0], clamped, v_out);
    } else {
        char[16] pad;
        cmac::gf128_dbl(&d[0], &d[0]);
        for (usz i = 0; i < 16; i++) pad[i] = 0;
        for (usz i = 0; i < pt_len; i++) pad[i] = pt[i];
        pad[pt_len] = 0x80;
        cmac::xor_block(&d[0], &d[0], &pad[0]);
        cmac::aes128_cmac(mac_ctx, &d[0], 16, v_out);
    }
}

fn void inc_be128(char* ctr) @inline {
    for (int i = 15; i >= 0; i--) {
        ctr[i] += 1;
        if (ctr[i] != 0) break;
    }
}

fn void siv_ctr(Aes128Ctx* enc_ctx, char* iv, char* inp, char* out, usz len) {
    char[16] ctr;
    char[16] ks;
    for (usz i = 0; i < 16; i++) ctr[i] = iv[i];
    ctr[8] &= 0x7f;
    ctr[12] &= 0x7f;

    usz off = 0;
    while (off < len) {
        aes::aes128_encrypt_block(enc_ctx, &ctr[0], &ks[0]);
        usz chunk = len - off;
        if (chunk > 16) chunk = 16;
        for (usz i = 0; i < chunk; i++) {
            out[off + i] = inp[off + i] ^ ks[i];
        }
        inc_be128(&ctr[0]);
        off += chunk;
    }
}

fn void siv_encrypt(
    SivCtx* ctx,
    char** ad_ptrs,
    usz* ad_lens,
    usz num_ad,
    char* pt,
    usz pt_len,
    char* iv_out,
    char* ct_out
) {
    s2v(&ctx.mac_ctx, ad_ptrs, ad_lens, num_ad, pt, pt_len, iv_out);
    siv_ctr(&ctx.enc_ctx, iv_out, pt, ct_out, pt_len);
}

fn bool siv_decrypt(
    SivCtx* ctx,
    char** ad_ptrs,
    usz* ad_lens,
    usz num_ad,
    char* iv_in,
    char* ct_in,
    usz ct_len,
    char* pt_out
) {
    char[16] expected_iv;
    siv_ctr(&ctx.enc_ctx, iv_in, ct_in, pt_out, ct_len);
    s2v(&ctx.mac_ctx, ad_ptrs, ad_lens, num_ad, pt_out, ct_len, &expected_iv[0]);

    char diff = 0;
    for (usz i = 0; i < 16; i++) {
        diff |= iv_in[i] ^ expected_iv[i];
    }
    if (diff != 0) {
        for (usz i = 0; i < ct_len; i++) {
            pt_out[i] = 0;
        }
        return false;
    }
    return true;
}
