module ascon_aead;
import ascon_perm;

@nogc nothrow:

private enum ulong ASCON_AEAD128_IV = 0x00001000808C0001UL;
private enum ulong ASCON_HASH256_IV = 0x0000080100CC0002UL;
private enum ulong ASCON_DSEP       = 0x8000000000000000UL;

private void aead_init(AsconState* st, const(ubyte)* key, const(ubyte)* nonce, ulong* k0_out, ulong* k1_out) {
    ulong k0 = load64_le(key);
    ulong k1 = load64_le(key + 8);
    ulong n0 = load64_le(nonce);
    ulong n1 = load64_le(nonce + 8);

    st.x[0] = ASCON_AEAD128_IV;
    st.x[1] = k0;
    st.x[2] = k1;
    st.x[3] = n0;
    st.x[4] = n1;

    ascon_permute(st, 12);
    st.x[3] ^= k0;
    st.x[4] ^= k1;

    *k0_out = k0;
    *k1_out = k1;
}

private void process_ad(AsconState* st, const(ubyte)* ad, size_t ad_len) {
    if (ad_len == 0) return;

    size_t i = 0;
    while (i + 16 <= ad_len) {
        st.x[0] ^= load64_le(ad + i);
        st.x[1] ^= load64_le(ad + i + 8);
        ascon_permute(st, 8);
        i += 16;
    }

    size_t rem = ad_len - i;
    if (rem >= 8) {
        st.x[0] ^= load64_le(ad + i);
        ubyte[8] buf = 0;
        for (size_t j = 0; j < rem - 8; j++) buf[j] = ad[i + 8 + j];
        buf[rem - 8] = 0x01;
        st.x[1] ^= load64_le(&buf[0]);
    } else {
        ubyte[8] buf = 0;
        for (size_t j = 0; j < rem; j++) buf[j] = ad[i + j];
        buf[rem] = 0x01;
        st.x[0] ^= load64_le(&buf[0]);
    }
    ascon_permute(st, 8);
}

private void aead_finalize(AsconState* st, ulong k0, ulong k1, ubyte* tag) {
    st.x[2] ^= k0;
    st.x[3] ^= k1;
    ascon_permute(st, 12);
    st.x[3] ^= k0;
    st.x[4] ^= k1;
    store64_le(tag, st.x[3]);
    store64_le(tag + 8, st.x[4]);
}

void ascon_aead128_encrypt(
    ubyte* ct,
    ubyte* tag,
    const(ubyte)* pt,
    size_t pt_len,
    const(ubyte)* ad,
    size_t ad_len,
    const(ubyte)* nonce,
    const(ubyte)* key
) {
    AsconState st;
    ulong k0 = 0, k1 = 0;
    aead_init(&st, key, nonce, &k0, &k1);
    process_ad(&st, ad, ad_len);
    st.x[4] ^= ASCON_DSEP;

    size_t i = 0;
    while (i + 16 <= pt_len) {
        st.x[0] ^= load64_le(pt + i);
        st.x[1] ^= load64_le(pt + i + 8);
        store64_le(ct + i, st.x[0]);
        store64_le(ct + i + 8, st.x[1]);
        ascon_permute(&st, 8);
        i += 16;
    }

    size_t rem = pt_len - i;
    if (rem > 8) {
        st.x[0] ^= load64_le(pt + i);
        store64_le(ct + i, st.x[0]);
        ubyte[8] buf = 0;
        for (size_t j = 0; j < rem - 8; j++) buf[j] = pt[i + 8 + j];
        buf[rem - 8] = 0x01;
        st.x[1] ^= load64_le(&buf[0]);
        ubyte[8] out_b = 0;
        store64_le(&out_b[0], st.x[1]);
        for (size_t j = 0; j < rem - 8; j++) ct[i + 8 + j] = out_b[j];
    } else if (rem == 8) {
        st.x[0] ^= load64_le(pt + i);
        store64_le(ct + i, st.x[0]);
        st.x[1] ^= 0x01;
    } else if (rem > 0) {
        ubyte[8] buf = 0;
        for (size_t j = 0; j < rem; j++) buf[j] = pt[i + j];
        buf[rem] = 0x01;
        st.x[0] ^= load64_le(&buf[0]);
        ubyte[8] out_b = 0;
        store64_le(&out_b[0], st.x[0]);
        for (size_t j = 0; j < rem; j++) ct[i + j] = out_b[j];
    } else {
        st.x[0] ^= 0x01;
    }

    aead_finalize(&st, k0, k1, tag);
}

bool ascon_aead128_decrypt(
    ubyte* pt,
    const(ubyte)* ct,
    size_t ct_len,
    const(ubyte)* tag,
    const(ubyte)* ad,
    size_t ad_len,
    const(ubyte)* nonce,
    const(ubyte)* key
) {
    AsconState st;
    ulong k0 = 0, k1 = 0;
    aead_init(&st, key, nonce, &k0, &k1);
    process_ad(&st, ad, ad_len);
    st.x[4] ^= ASCON_DSEP;

    size_t i = 0;
    while (i + 16 <= ct_len) {
        ulong c0 = load64_le(ct + i);
        ulong c1 = load64_le(ct + i + 8);
        store64_le(pt + i, st.x[0] ^ c0);
        store64_le(pt + i + 8, st.x[1] ^ c1);
        st.x[0] = c0;
        st.x[1] = c1;
        ascon_permute(&st, 8);
        i += 16;
    }

    size_t rem = ct_len - i;
    if (rem > 8) {
        ulong c0 = load64_le(ct + i);
        store64_le(pt + i, st.x[0] ^ c0);
        st.x[0] = c0;

        ubyte[8] buf = 0;
        for (size_t j = 0; j < rem - 8; j++) buf[j] = ct[i + 8 + j];
        ulong c1 = load64_le(&buf[0]);
        ulong m1 = st.x[1] ^ c1;
        store64_le(&buf[0], m1);
        for (size_t j = 0; j < rem - 8; j++) pt[i + 8 + j] = buf[j];

        ulong mask = (1UL << ((rem - 8) * 8)) - 1UL;
        st.x[1] = (st.x[1] & ~mask) | (c1 & mask);
        st.x[1] ^= 0x01UL << ((rem - 8) * 8);
    } else if (rem == 8) {
        ulong c0 = load64_le(ct + i);
        store64_le(pt + i, st.x[0] ^ c0);
        st.x[0] = c0;
        st.x[1] ^= 0x01;
    } else if (rem > 0) {
        ubyte[8] buf = 0;
        for (size_t j = 0; j < rem; j++) buf[j] = ct[i + j];
        ulong c0 = load64_le(&buf[0]);
        ulong m0 = st.x[0] ^ c0;
        store64_le(&buf[0], m0);
        for (size_t j = 0; j < rem; j++) pt[i + j] = buf[j];

        ulong mask = (1UL << (rem * 8)) - 1UL;
        st.x[0] = (st.x[0] & ~mask) | (c0 & mask);
        st.x[0] ^= 0x01UL << (rem * 8);
    } else {
        st.x[0] ^= 0x01;
    }

    ubyte[16] computed_tag = 0;
    aead_finalize(&st, k0, k1, &computed_tag[0]);

    ubyte diff = 0;
    for (size_t j = 0; j < 16; j++) {
        diff |= tag[j] ^ computed_tag[j];
    }
    if (diff != 0) {
        for (size_t j = 0; j < ct_len; j++) pt[j] = 0;
        return false;
    }
    return true;
}

struct AsconHash256 {
    AsconState st;
    ubyte[8] buf;
    size_t buf_len;
}

void ascon_hash256_init(AsconHash256* h) {
    h.st.x[0] = ASCON_HASH256_IV;
    h.st.x[1] = 0;
    h.st.x[2] = 0;
    h.st.x[3] = 0;
    h.st.x[4] = 0;
    ascon_permute(&h.st, 12);
    h.buf_len = 0;
}

void ascon_hash256_update(AsconHash256* h, const(ubyte)* data, size_t len) {
    if (len == 0) return;
    size_t off = 0;
    if (h.buf_len > 0) {
        size_t need = 8 - h.buf_len;
        size_t take = len < need ? len : need;
        for (size_t j = 0; j < take; j++) {
            h.buf[h.buf_len + j] = data[j];
        }
        h.buf_len += take;
        off += take;
        if (h.buf_len == 8) {
            h.st.x[0] ^= load64_le(&h.buf[0]);
            ascon_permute(&h.st, 12);
            h.buf_len = 0;
        }
    }
    while (off + 8 <= len) {
        h.st.x[0] ^= load64_le(data + off);
        ascon_permute(&h.st, 12);
        off += 8;
    }
    if (off < len) {
        size_t rem = len - off;
        for (size_t j = 0; j < rem; j++) {
            h.buf[j] = data[off + j];
        }
        h.buf_len = rem;
    }
}

void ascon_hash256_final(AsconHash256* h, ubyte* out32) {
    for (size_t j = h.buf_len; j < 8; j++) {
        h.buf[j] = 0;
    }
    h.buf[h.buf_len] = 0x01;
    h.st.x[0] ^= load64_le(&h.buf[0]);
    ascon_permute(&h.st, 12);

    for (size_t b = 0; b < 4; b++) {
        store64_le(out32 + b * 8, h.st.x[0]);
        if (b < 3) {
            ascon_permute(&h.st, 12);
        }
    }
}
