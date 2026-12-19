module keccak12;

const ulong[12] RC12 = {
    0x000000008000808b,
    0x800000000000008b,
    0x8000000000008089,
    0x8000000000008003,
    0x8000000000008002,
    0x8000000000000080,
    0x000000000000800a,
    0x800000008000000a,
    0x8000000080008081,
    0x8000000000008080,
    0x0000000080000001,
    0x8000000080008008,
};

const uint[24] RHO_OFFSETS = {
    1,  3,  6,  10, 15, 21, 28, 36,
    45, 55, 2,  14, 27, 41, 56, 8,
    25, 43, 62, 18, 39, 61, 20, 44,
};

const uint[24] PI_LANES = {
    10, 7,  11, 17, 18, 3,  5,  16,
    8,  21, 24, 4,  15, 23, 19, 13,
    12, 2,  20, 14, 22, 9,  6,  1,
};

const usz TURBOSHAKE_RATE = 168;

struct Sponge {
    ulong[25] state;
    char[168] buf;
    usz pos;
}

fn ulong rol64(ulong x, uint n) @inline {
    return (x << n) | (x >> (64 - n));
}

fn void keccak_p12(ulong* st) {
    ulong[5] bc;
    for (uint r = 0; r < 12; r++) {
        // Theta
        for (uint x = 0; x < 5; x++) {
            bc[x] = st[x] ^ st[x + 5] ^ st[x + 10] ^ st[x + 15] ^ st[x + 20];
        }
        for (uint x = 0; x < 5; x++) {
            ulong t = bc[(x + 4) % 5] ^ rol64(bc[(x + 1) % 5], 1);
            for (uint y = 0; y < 25; y += 5) {
                st[y + x] ^= t;
            }
        }

        // Rho + Pi
        ulong t = st[1];
        for (uint i = 0; i < 24; i++) {
            uint j = PI_LANES[i];
            bc[0] = st[j];
            st[j] = rol64(t, RHO_OFFSETS[i]);
            t = bc[0];
        }

        // Chi
        for (uint y = 0; y < 25; y += 5) {
            for (uint x = 0; x < 5; x++) {
                bc[x] = st[y + x];
            }
            for (uint x = 0; x < 5; x++) {
                st[y + x] ^= (~bc[(x + 1) % 5]) & bc[(x + 2) % 5];
            }
        }

        // Iota
        st[0] ^= RC12[r];
    }
}

fn void xor_block(ulong* st, char* blk) @inline {
    for (usz i = 0; i < 21; i++) {
        usz o = i * 8;
        ulong w = ((ulong)blk[o])
            | ((ulong)blk[o + 1] << 8)
            | ((ulong)blk[o + 2] << 16)
            | ((ulong)blk[o + 3] << 24)
            | ((ulong)blk[o + 4] << 32)
            | ((ulong)blk[o + 5] << 40)
            | ((ulong)blk[o + 6] << 48)
            | ((ulong)blk[o + 7] << 56);
        st[i] ^= w;
    }
}

fn void sponge_init(Sponge* sp) {
    for (usz i = 0; i < 25; i++) sp.state[i] = 0;
    sp.pos = 0;
}

fn void sponge_absorb(Sponge* sp, char* data, usz len) {
    usz off = 0;
    if (sp.pos > 0) {
        usz take = TURBOSHAKE_RATE - sp.pos;
        if (len < take) take = len;
        for (usz i = 0; i < take; i++) {
            sp.buf[sp.pos + i] = data[i];
        }
        sp.pos += take;
        off += take;
        if (sp.pos == TURBOSHAKE_RATE) {
            xor_block(&sp.state[0], &sp.buf[0]);
            keccak_p12(&sp.state[0]);
            sp.pos = 0;
        }
    }

    while (off + TURBOSHAKE_RATE <= len) {
        xor_block(&sp.state[0], data + off);
        keccak_p12(&sp.state[0]);
        off += TURBOSHAKE_RATE;
    }

    while (off < len) {
        sp.buf[sp.pos++] = data[off++];
    }
}

fn void sponge_finalize(Sponge* sp, char ds) {
    for (usz i = sp.pos; i < TURBOSHAKE_RATE; i++) {
        sp.buf[i] = 0;
    }
    sp.buf[sp.pos] = ds;
    sp.buf[TURBOSHAKE_RATE - 1] |= (char)0x80;
    xor_block(&sp.state[0], &sp.buf[0]);
    keccak_p12(&sp.state[0]);
    sp.pos = 0;
}

fn void sponge_squeeze(Sponge* sp, char* out, usz outlen) {
    usz off = 0;
    while (off < outlen) {
        if (sp.pos == TURBOSHAKE_RATE) {
            keccak_p12(&sp.state[0]);
            sp.pos = 0;
        }
        usz avail = TURBOSHAKE_RATE - sp.pos;
        usz need = outlen - off;
        usz take = avail < need ? avail : need;
        for (usz i = 0; i < take; i++) {
            usz p = sp.pos + i;
            ulong w = sp.state[p >> 3];
            out[off + i] = (char)(w >> ((p & 7) << 3));
        }
        sp.pos += take;
        off += take;
    }
}
