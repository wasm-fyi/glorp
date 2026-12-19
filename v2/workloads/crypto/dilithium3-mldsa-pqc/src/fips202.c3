module fips202;

const uint SHAKE128_RATE = 168;
const uint SHAKE256_RATE = 136;

struct KeccakState {
    ulong[25] s;
    uint pos;
}

const ulong[24] KECCAKF_RC = {
    0x0000000000000001, 0x0000000000008082,
    0x800000000000808a, 0x8000000080008000,
    0x000000000000808b, 0x0000000080000001,
    0x8000000080008081, 0x8000000000008009,
    0x000000000000008a, 0x0000000000000088,
    0x0000000080008009, 0x000000008000000a,
    0x000000008000808b, 0x800000000000008b,
    0x8000000000008089, 0x8000000000008003,
    0x8000000000008002, 0x8000000000000080,
    0x000000000000800a, 0x800000008000000a,
    0x8000000080008081, 0x8000000000008080,
    0x0000000080000001, 0x8000000080008008
};

fn ulong rol64(ulong x, uint s) @inline {
    return (x << s) | (x >> (64 - s));
}

fn ulong load64_le(char* p) @inline {
    ulong r = 0;
    for (uint i = 0; i < 8; i++) {
        r |= ((ulong)p[i]) << (8 * i);
    }
    return r;
}

fn void store64_le(char* p, ulong v) @inline {
    for (uint i = 0; i < 8; i++) {
        p[i] = (char)(v >> (8 * i));
    }
}

fn void keccak_f1600(ulong* st) {
    ulong aba = st[0];  ulong abe = st[1];  ulong abi = st[2];  ulong abo = st[3];  ulong abu = st[4];
    ulong aga = st[5];  ulong age = st[6];  ulong agi = st[7];  ulong ago = st[8];  ulong agu = st[9];
    ulong aka = st[10]; ulong ake = st[11]; ulong aki = st[12]; ulong ako = st[13]; ulong aku = st[14];
    ulong ama = st[15]; ulong ame = st[16]; ulong ami = st[17]; ulong amo = st[18]; ulong amu = st[19];
    ulong asa = st[20]; ulong ase = st[21]; ulong asi = st[22]; ulong aso = st[23]; ulong asu = st[24];

    for (uint round = 0; round < 24; round += 2) {
        // Round 1
        ulong bca = aba ^ aga ^ aka ^ ama ^ asa;
        ulong bce = abe ^ age ^ ake ^ ame ^ ase;
        ulong bci = abi ^ agi ^ aki ^ ami ^ asi;
        ulong bco = abo ^ ago ^ ako ^ amo ^ aso;
        ulong bcu = abu ^ agu ^ aku ^ amu ^ asu;

        ulong da = bcu ^ rol64(bce, 1);
        ulong de = bca ^ rol64(bci, 1);
        ulong di = bce ^ rol64(bco, 1);
        ulong d_o = bci ^ rol64(bcu, 1);
        ulong du = bco ^ rol64(bca, 1);

        aba ^= da; bca = aba;
        age ^= de; bce = rol64(age, 44);
        aki ^= di; bci = rol64(aki, 43);
        amo ^= d_o; bco = rol64(amo, 21);
        asu ^= du; bcu = rol64(asu, 14);
        ulong eba = bca ^ ((~bce) & bci) ^ KECCAKF_RC[round];
        ulong ebe = bce ^ ((~bci) & bco);
        ulong ebi = bci ^ ((~bco) & bcu);
        ulong ebo = bco ^ ((~bcu) & bca);
        ulong ebu = bcu ^ ((~bca) & bce);

        abo ^= d_o; bca = rol64(abo, 28);
        agu ^= du; bce = rol64(agu, 20);
        aka ^= da; bci = rol64(aka, 3);
        ame ^= de; bco = rol64(ame, 45);
        asi ^= di; bcu = rol64(asi, 61);
        ulong ega = bca ^ ((~bce) & bci);
        ulong ege = bce ^ ((~bci) & bco);
        ulong egi = bci ^ ((~bco) & bcu);
        ulong ego = bco ^ ((~bcu) & bca);
        ulong egu = bcu ^ ((~bca) & bce);

        abe ^= de; bca = rol64(abe, 1);
        agi ^= di; bce = rol64(agi, 6);
        ako ^= d_o; bci = rol64(ako, 25);
        amu ^= du; bco = rol64(amu, 8);
        asa ^= da; bcu = rol64(asa, 18);
        ulong eka = bca ^ ((~bce) & bci);
        ulong eke = bce ^ ((~bci) & bco);
        ulong eki = bci ^ ((~bco) & bcu);
        ulong eko = bco ^ ((~bcu) & bca);
        ulong eku = bcu ^ ((~bca) & bce);

        abu ^= du; bca = rol64(abu, 27);
        aga ^= da; bce = rol64(aga, 36);
        ake ^= de; bci = rol64(ake, 10);
        ami ^= di; bco = rol64(ami, 15);
        aso ^= d_o; bcu = rol64(aso, 56);
        ulong ema = bca ^ ((~bce) & bci);
        ulong eme = bce ^ ((~bci) & bco);
        ulong emi = bci ^ ((~bco) & bcu);
        ulong emo = bco ^ ((~bcu) & bca);
        ulong emu = bcu ^ ((~bca) & bce);

        abi ^= di; bca = rol64(abi, 62);
        ago ^= d_o; bce = rol64(ago, 55);
        aku ^= du; bci = rol64(aku, 39);
        ama ^= da; bco = rol64(ama, 41);
        ase ^= de; bcu = rol64(ase, 2);
        ulong esa = bca ^ ((~bce) & bci);
        ulong ese = bce ^ ((~bci) & bco);
        ulong esi = bci ^ ((~bco) & bcu);
        ulong eso = bco ^ ((~bcu) & bca);
        ulong esu = bcu ^ ((~bca) & bce);

        // Round 2
        bca = eba ^ ega ^ eka ^ ema ^ esa;
        bce = ebe ^ ege ^ eke ^ eme ^ ese;
        bci = ebi ^ egi ^ eki ^ emi ^ esi;
        bco = ebo ^ ego ^ eko ^ emo ^ eso;
        bcu = ebu ^ egu ^ eku ^ emu ^ esu;

        da = bcu ^ rol64(bce, 1);
        de = bca ^ rol64(bci, 1);
        di = bce ^ rol64(bco, 1);
        d_o = bci ^ rol64(bcu, 1);
        du = bco ^ rol64(bca, 1);

        eba ^= da; bca = eba;
        ege ^= de; bce = rol64(ege, 44);
        eki ^= di; bci = rol64(eki, 43);
        emo ^= d_o; bco = rol64(emo, 21);
        esu ^= du; bcu = rol64(esu, 14);
        aba = bca ^ ((~bce) & bci) ^ KECCAKF_RC[round + 1];
        abe = bce ^ ((~bci) & bco);
        abi = bci ^ ((~bco) & bcu);
        abo = bco ^ ((~bcu) & bca);
        abu = bcu ^ ((~bca) & bce);

        ebo ^= d_o; bca = rol64(ebo, 28);
        egu ^= du; bce = rol64(egu, 20);
        eka ^= da; bci = rol64(eka, 3);
        eme ^= de; bco = rol64(eme, 45);
        esi ^= di; bcu = rol64(esi, 61);
        aga = bca ^ ((~bce) & bci);
        age = bce ^ ((~bci) & bco);
        agi = bci ^ ((~bco) & bcu);
        ago = bco ^ ((~bcu) & bca);
        agu = bcu ^ ((~bca) & bce);

        ebe ^= de; bca = rol64(ebe, 1);
        egi ^= di; bce = rol64(egi, 6);
        eko ^= d_o; bci = rol64(eko, 25);
        emu ^= du; bco = rol64(emu, 8);
        esa ^= da; bcu = rol64(esa, 18);
        aka = bca ^ ((~bce) & bci);
        ake = bce ^ ((~bci) & bco);
        aki = bci ^ ((~bco) & bcu);
        ako = bco ^ ((~bcu) & bca);
        aku = bcu ^ ((~bca) & bce);

        ebu ^= du; bca = rol64(ebu, 27);
        ega ^= da; bce = rol64(ega, 36);
        eke ^= de; bci = rol64(eke, 10);
        emi ^= di; bco = rol64(emi, 15);
        eso ^= d_o; bcu = rol64(eso, 56);
        ama = bca ^ ((~bce) & bci);
        ame = bce ^ ((~bci) & bco);
        ami = bci ^ ((~bco) & bcu);
        amo = bco ^ ((~bcu) & bca);
        amu = bcu ^ ((~bca) & bce);

        ebi ^= di; bca = rol64(ebi, 62);
        ego ^= d_o; bce = rol64(ego, 55);
        eku ^= du; bci = rol64(eku, 39);
        ema ^= da; bco = rol64(ema, 41);
        ese ^= de; bcu = rol64(ese, 2);
        asa = bca ^ ((~bce) & bci);
        ase = bce ^ ((~bci) & bco);
        asi = bci ^ ((~bco) & bcu);
        aso = bco ^ ((~bcu) & bca);
        asu = bcu ^ ((~bca) & bce);
    }

    st[0] = aba;  st[1] = abe;  st[2] = abi;  st[3] = abo;  st[4] = abu;
    st[5] = aga;  st[6] = age;  st[7] = agi;  st[8] = ago;  st[9] = agu;
    st[10] = aka; st[11] = ake; st[12] = aki; st[13] = ako; st[14] = aku;
    st[15] = ama; st[16] = ame; st[17] = ami; st[18] = amo; st[19] = amu;
    st[20] = asa; st[21] = ase; st[22] = asi; st[23] = aso; st[24] = asu;
}

fn void keccak_init(KeccakState* st) {
    for (uint i = 0; i < 25; i++) {
        st.s[i] = 0;
    }
    st.pos = 0;
}

fn void keccak_absorb(KeccakState* st, uint rate, char* input, uint inlen) {
    uint pos = st.pos;
    uint idx = 0;
    while (idx < inlen) {
        uint word_idx = pos >> 3;
        uint byte_off = pos & 7;
        st.s[word_idx] ^= ((ulong)input[idx]) << (8 * byte_off);
        pos++;
        idx++;
        if (pos == rate) {
            keccak_f1600(&st.s[0]);
            pos = 0;
        }
    }
    st.pos = pos;
}

fn void keccak_finalize(KeccakState* st, uint rate, char pad) {
    uint pos = st.pos;
    st.s[pos >> 3] ^= ((ulong)pad) << (8 * (pos & 7));
    st.s[(rate - 1) >> 3] ^= ((ulong)0x80) << (8 * ((rate - 1) & 7));
    st.pos = rate;
}

fn void keccak_squeeze(KeccakState* st, uint rate, char* out, uint outlen) {
    uint pos = st.pos;
    uint idx = 0;
    while (idx < outlen) {
        if (pos == rate) {
            keccak_f1600(&st.s[0]);
            pos = 0;
        }
        ulong w = st.s[pos >> 3];
        out[idx] = (char)(w >> (8 * (pos & 7)));
        pos++;
        idx++;
    }
    st.pos = pos;
}

fn void keccak_squeezeblocks(KeccakState* st, uint rate, char* out, uint nblocks) {
    for (uint b = 0; b < nblocks; b++) {
        keccak_f1600(&st.s[0]);
        uint nwords = rate >> 3;
        for (uint i = 0; i < nwords; i++) {
            store64_le(&out[b * rate + i * 8], st.s[i]);
        }
    }
}

fn void shake128_init(KeccakState* st) {
    keccak_init(st);
}

fn void shake128_absorb(KeccakState* st, char* input, uint inlen) {
    keccak_absorb(st, SHAKE128_RATE, input, inlen);
}

fn void shake128_finalize(KeccakState* st) {
    keccak_finalize(st, SHAKE128_RATE, 0x1F);
}

fn void shake128_squeezeblocks(KeccakState* st, char* out, uint nblocks) {
    keccak_squeezeblocks(st, SHAKE128_RATE, out, nblocks);
}

fn void shake256_init(KeccakState* st) {
    keccak_init(st);
}

fn void shake256_absorb(KeccakState* st, char* input, uint inlen) {
    keccak_absorb(st, SHAKE256_RATE, input, inlen);
}

fn void shake256_finalize(KeccakState* st) {
    keccak_finalize(st, SHAKE256_RATE, 0x1F);
}

fn void shake256_squeeze(KeccakState* st, char* out, uint outlen) {
    keccak_squeeze(st, SHAKE256_RATE, out, outlen);
}

fn void shake256_squeezeblocks(KeccakState* st, char* out, uint nblocks) {
    keccak_squeezeblocks(st, SHAKE256_RATE, out, nblocks);
}

fn void shake256(char* out, uint outlen, char* input, uint inlen) {
    KeccakState st;
    shake256_init(&st);
    shake256_absorb(&st, input, inlen);
    shake256_finalize(&st);
    shake256_squeeze(&st, out, outlen);
}

fn void shake128_stream_init(KeccakState* st, char* seed, ushort nonce) {
    char[2] t;
    t[0] = (char)(nonce & 0xFF);
    t[1] = (char)(nonce >> 8);
    shake128_init(st);
    shake128_absorb(st, seed, 32);
    shake128_absorb(st, &t[0], 2);
    shake128_finalize(st);
}

fn void shake256_stream_init(KeccakState* st, char* seed, ushort nonce) {
    char[2] t;
    t[0] = (char)(nonce & 0xFF);
    t[1] = (char)(nonce >> 8);
    shake256_init(st);
    shake256_absorb(st, seed, 64);
    shake256_absorb(st, &t[0], 2);
    shake256_finalize(st);
}
