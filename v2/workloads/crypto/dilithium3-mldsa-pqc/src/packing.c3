module packing;

import params;
import ntt;

// Pack/unpack t1 (10 bits per coefficient, 320 bytes)
fn void polyt1_pack(char* r, ntt::Poly* a) {
    for (uint i = 0; i < 64; i++) {
        uint t0 = (uint)a.coeffs[4 * i + 0];
        uint t1 = (uint)a.coeffs[4 * i + 1];
        uint t2 = (uint)a.coeffs[4 * i + 2];
        uint t3 = (uint)a.coeffs[4 * i + 3];
        r[5 * i + 0] = (char)(t0 >> 0);
        r[5 * i + 1] = (char)((t0 >> 8) | (t1 << 2));
        r[5 * i + 2] = (char)((t1 >> 6) | (t2 << 4));
        r[5 * i + 3] = (char)((t2 >> 4) | (t3 << 6));
        r[5 * i + 4] = (char)(t3 >> 2);
    }
}

fn void polyt1_unpack(ntt::Poly* r, char* a) {
    for (uint i = 0; i < 64; i++) {
        uint b0 = (uint)a[5 * i + 0];
        uint b1 = (uint)a[5 * i + 1];
        uint b2 = (uint)a[5 * i + 2];
        uint b3 = (uint)a[5 * i + 3];
        uint b4 = (uint)a[5 * i + 4];
        r.coeffs[4 * i + 0] = (int)((b0 | (b1 << 8)) & 0x3FF);
        r.coeffs[4 * i + 1] = (int)(((b1 >> 2) | (b2 << 6)) & 0x3FF);
        r.coeffs[4 * i + 2] = (int)(((b2 >> 4) | (b3 << 4)) & 0x3FF);
        r.coeffs[4 * i + 3] = (int)(((b3 >> 6) | (b4 << 2)) & 0x3FF);
    }
}

// Pack/unpack t0 (13 bits per coefficient, 416 bytes)
fn void polyt0_pack(char* r, ntt::Poly* a) {
    uint[8] t;
    for (uint i = 0; i < 32; i++) {
        for (uint j = 0; j < 8; j++) {
            t[j] = (uint)((1 << (params::D - 1)) - a.coeffs[8 * i + j]);
        }
        r[13 * i + 0]  = (char)(t[0]);
        r[13 * i + 1]  = (char)((t[0] >> 8) | (t[1] << 5));
        r[13 * i + 2]  = (char)(t[1] >> 3);
        r[13 * i + 3]  = (char)((t[1] >> 11) | (t[2] << 2));
        r[13 * i + 4]  = (char)((t[2] >> 6) | (t[3] << 7));
        r[13 * i + 5]  = (char)(t[3] >> 1);
        r[13 * i + 6]  = (char)((t[3] >> 9) | (t[4] << 4));
        r[13 * i + 7]  = (char)(t[4] >> 4);
        r[13 * i + 8]  = (char)((t[4] >> 12) | (t[5] << 1));
        r[13 * i + 9]  = (char)((t[5] >> 7) | (t[6] << 6));
        r[13 * i + 10] = (char)(t[6] >> 2);
        r[13 * i + 11] = (char)((t[6] >> 10) | (t[7] << 3));
        r[13 * i + 12] = (char)(t[7] >> 5);
    }
}

fn void polyt0_unpack(ntt::Poly* r, char* a) {
    const int HALF = 1 << (params::D - 1);
    for (uint i = 0; i < 32; i++) {
        uint b0  = (uint)a[13 * i + 0];
        uint b1  = (uint)a[13 * i + 1];
        uint b2  = (uint)a[13 * i + 2];
        uint b3  = (uint)a[13 * i + 3];
        uint b4  = (uint)a[13 * i + 4];
        uint b5  = (uint)a[13 * i + 5];
        uint b6  = (uint)a[13 * i + 6];
        uint b7  = (uint)a[13 * i + 7];
        uint b8  = (uint)a[13 * i + 8];
        uint b9  = (uint)a[13 * i + 9];
        uint b10 = (uint)a[13 * i + 10];
        uint b11 = (uint)a[13 * i + 11];
        uint b12 = (uint)a[13 * i + 12];

        r.coeffs[8 * i + 0] = HALF - (int)((b0 | (b1 << 8)) & 0x1FFF);
        r.coeffs[8 * i + 1] = HALF - (int)(((b1 >> 5) | (b2 << 3) | (b3 << 11)) & 0x1FFF);
        r.coeffs[8 * i + 2] = HALF - (int)(((b3 >> 2) | (b4 << 6)) & 0x1FFF);
        r.coeffs[8 * i + 3] = HALF - (int)(((b4 >> 7) | (b5 << 1) | (b6 << 9)) & 0x1FFF);
        r.coeffs[8 * i + 4] = HALF - (int)(((b6 >> 4) | (b7 << 4) | (b8 << 12)) & 0x1FFF);
        r.coeffs[8 * i + 5] = HALF - (int)(((b8 >> 1) | (b9 << 7)) & 0x1FFF);
        r.coeffs[8 * i + 6] = HALF - (int)(((b9 >> 6) | (b10 << 2) | (b11 << 10)) & 0x1FFF);
        r.coeffs[8 * i + 7] = HALF - (int)(((b11 >> 3) | (b12 << 5)) & 0x1FFF);
    }
}

// Pack/unpack eta=4 (4 bits per coefficient, 128 bytes)
fn void polyeta_pack(char* r, ntt::Poly* a) {
    for (uint i = 0; i < 128; i++) {
        uint t0 = (uint)(params::ETA - a.coeffs[2 * i + 0]);
        uint t1 = (uint)(params::ETA - a.coeffs[2 * i + 1]);
        r[i] = (char)(t0 | (t1 << 4));
    }
}

fn void polyeta_unpack(ntt::Poly* r, char* a) {
    for (uint i = 0; i < 128; i++) {
        uint b = (uint)a[i];
        r.coeffs[2 * i + 0] = params::ETA - (int)(b & 0x0F);
        r.coeffs[2 * i + 1] = params::ETA - (int)(b >> 4);
    }
}

// Pack/unpack z for GAMMA1 = 2^19 (20 bits per coefficient, 640 bytes)
fn void polyz_pack(char* r, ntt::Poly* a) {
    for (uint i = 0; i < 128; i++) {
        uint t0 = (uint)(params::GAMMA1 - a.coeffs[2 * i + 0]);
        uint t1 = (uint)(params::GAMMA1 - a.coeffs[2 * i + 1]);
        r[5 * i + 0] = (char)(t0);
        r[5 * i + 1] = (char)(t0 >> 8);
        r[5 * i + 2] = (char)((t0 >> 16) | (t1 << 4));
        r[5 * i + 3] = (char)(t1 >> 4);
        r[5 * i + 4] = (char)(t1 >> 12);
    }
}

fn void polyz_unpack(ntt::Poly* r, char* a) {
    for (uint i = 0; i < 128; i++) {
        uint b0 = (uint)a[5 * i + 0];
        uint b1 = (uint)a[5 * i + 1];
        uint b2 = (uint)a[5 * i + 2];
        uint b3 = (uint)a[5 * i + 3];
        uint b4 = (uint)a[5 * i + 4];
        uint t0 = (b0 | (b1 << 8) | (b2 << 16)) & 0xFFFFF;
        uint t1 = ((b2 >> 4) | (b3 << 4) | (b4 << 12)) & 0xFFFFF;
        r.coeffs[2 * i + 0] = params::GAMMA1 - (int)t0;
        r.coeffs[2 * i + 1] = params::GAMMA1 - (int)t1;
    }
}

// Pack w1 (4 bits per coefficient, 128 bytes)
fn void polyw1_pack(char* r, ntt::Poly* a) {
    for (uint i = 0; i < 128; i++) {
        r[i] = (char)((uint)a.coeffs[2 * i + 0] | ((uint)a.coeffs[2 * i + 1] << 4));
    }
}

fn void polyveck_pack_w1(char* r, ntt::PolyVecK* w1) {
    for (uint i = 0; i < params::K; i++) {
        polyw1_pack(&r[i * params::POLYW1_PACKEDBYTES], &w1.vec[i]);
    }
}

// Public key: rho (32) || t1 (6 * 320)
fn void pack_pk(char* pk, char* rho, ntt::PolyVecK* t1) {
    for (uint i = 0; i < params::SEEDBYTES; i++) pk[i] = rho[i];
    uint off = params::SEEDBYTES;
    for (uint i = 0; i < params::K; i++) {
        polyt1_pack(&pk[off], &t1.vec[i]);
        off += params::POLYT1_PACKEDBYTES;
    }
}

fn void unpack_pk(char* rho, ntt::PolyVecK* t1, char* pk) {
    for (uint i = 0; i < params::SEEDBYTES; i++) rho[i] = pk[i];
    uint off = params::SEEDBYTES;
    for (uint i = 0; i < params::K; i++) {
        polyt1_unpack(&t1.vec[i], &pk[off]);
        off += params::POLYT1_PACKEDBYTES;
    }
}

// Secret key: rho (32) || key (32) || tr (64) || s1 (5*128) || s2 (6*128) || t0 (6*416)
fn void pack_sk(char* sk, char* rho, char* tr, char* key, ntt::PolyVecK* t0, ntt::PolyVecL* s1, ntt::PolyVecK* s2) {
    uint off = 0;
    for (uint i = 0; i < params::SEEDBYTES; i++) sk[off++] = rho[i];
    for (uint i = 0; i < params::SEEDBYTES; i++) sk[off++] = key[i];
    for (uint i = 0; i < params::TRBYTES; i++) sk[off++] = tr[i];
    for (uint i = 0; i < params::L; i++) {
        polyeta_pack(&sk[off], &s1.vec[i]);
        off += params::POLYETA_PACKEDBYTES;
    }
    for (uint i = 0; i < params::K; i++) {
        polyeta_pack(&sk[off], &s2.vec[i]);
        off += params::POLYETA_PACKEDBYTES;
    }
    for (uint i = 0; i < params::K; i++) {
        polyt0_pack(&sk[off], &t0.vec[i]);
        off += params::POLYT0_PACKEDBYTES;
    }
}

fn void unpack_sk(char* rho, char* tr, char* key, ntt::PolyVecK* t0, ntt::PolyVecL* s1, ntt::PolyVecK* s2, char* sk) {
    uint off = 0;
    for (uint i = 0; i < params::SEEDBYTES; i++) rho[i] = sk[off++];
    for (uint i = 0; i < params::SEEDBYTES; i++) key[i] = sk[off++];
    for (uint i = 0; i < params::TRBYTES; i++) tr[i] = sk[off++];
    for (uint i = 0; i < params::L; i++) {
        polyeta_unpack(&s1.vec[i], &sk[off]);
        off += params::POLYETA_PACKEDBYTES;
    }
    for (uint i = 0; i < params::K; i++) {
        polyeta_unpack(&s2.vec[i], &sk[off]);
        off += params::POLYETA_PACKEDBYTES;
    }
    for (uint i = 0; i < params::K; i++) {
        polyt0_unpack(&t0.vec[i], &sk[off]);
        off += params::POLYT0_PACKEDBYTES;
    }
}

// Signature: c_tilde (48) || z (5*640) || h (OMEGA + K = 61)
fn void pack_sig(char* sig, char* c_tilde, ntt::PolyVecL* z, ntt::PolyVecK* h) {
    uint off = 0;
    for (uint i = 0; i < params::CTILDEBYTES; i++) sig[off++] = c_tilde[i];
    for (uint i = 0; i < params::L; i++) {
        polyz_pack(&sig[off], &z.vec[i]);
        off += params::POLYZ_PACKEDBYTES;
    }
    for (uint i = 0; i < params::POLYVECH_PACKEDBYTES; i++) {
        sig[off + i] = 0;
    }
    uint k = 0;
    for (uint i = 0; i < params::K; i++) {
        for (uint j = 0; j < params::N; j++) {
            if (h.vec[i].coeffs[j] != 0) {
                sig[off + k] = (char)j;
                k++;
            }
        }
        sig[off + params::OMEGA + i] = (char)k;
    }
}

fn int unpack_sig(char* c_tilde, ntt::PolyVecL* z, ntt::PolyVecK* h, char* sig) {
    uint off = 0;
    for (uint i = 0; i < params::CTILDEBYTES; i++) c_tilde[i] = sig[off++];
    for (uint i = 0; i < params::L; i++) {
        polyz_unpack(&z.vec[i], &sig[off]);
        off += params::POLYZ_PACKEDBYTES;
    }
    uint k = 0;
    for (uint i = 0; i < params::K; i++) {
        for (uint j = 0; j < params::N; j++) h.vec[i].coeffs[j] = 0;
        uint limit = (uint)sig[off + params::OMEGA + i];
        if (limit < k || limit > params::OMEGA) return 1;
        for (uint j = k; j < limit; j++) {
            uint idx = (uint)sig[off + j];
            if (j > k && idx <= (uint)sig[off + j - 1]) return 1;
            h.vec[i].coeffs[idx] = 1;
        }
        k = limit;
    }
    for (uint j = k; j < params::OMEGA; j++) {
        if (sig[off + j] != 0) return 1;
    }
    return 0;
}
