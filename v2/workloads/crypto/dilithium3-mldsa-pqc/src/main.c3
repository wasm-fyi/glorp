module main;

import params;
import fips202;
import ntt;
import mldsa;

// Static workspace and buffers (reset every benchmark invocation for strict idempotency)
mldsa::MlDsaWorkspace g_ws;
char[params::CRYPTO_PUBLICKEYBYTES] g_pk;
char[params::CRYPTO_SECRETKEYBYTES] g_sk;
char[params::CRYPTO_BYTES] g_sig;

fn ulong fnv1a64_bytes(ulong h, char* data, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

// Verify NTT round-trip identity and SHAKE256 known-answer test before benchmarking
fn ulong self_check() {
    // 1. SHAKE256("") first 8 bytes == 46b9dd2b0ba88d13
    char[8] out;
    char[1] empty;
    fips202::shake256(&out[0], 8, &empty[0], 0);
    if (out[0] != 0x46 || out[1] != 0xB9 || out[2] != 0xDD || out[3] != 0x2B) {
        return 0xDEAD0001;
    }
    if (out[4] != 0x0B || out[5] != 0xA8 || out[6] != 0x8D || out[7] != 0x13) {
        return 0xDEAD0002;
    }

    // 2. Forward NTT -> Inverse NTT round-trip identity (scaled by MONT)
    ntt::Poly p;
    for (uint i = 0; i < 256; i++) {
        p.coeffs[i] = (int)((i * 31337 + 17) % params::Q) - params::Q / 2;
    }
    ntt::Poly orig = p;
    ntt::poly_ntt(&p);
    ntt::poly_invntt_tomont(&p);
    for (uint i = 0; i < 256; i++) {
        // invntt_tomont scales by R = 2^32 mod Q; montgomery_reduce(p * 1) divides by R
        int got = params::freeze(params::montgomery_reduce((long)p.coeffs[i]));
        int want = params::freeze(orig.coeffs[i]);
        if (got != want) return 0xDEAD0100 + (ulong)i;
    }
    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = self_check();
    if (err != 0) return err;

    ulong h = 14695981039346656037;

    // 2 distinct ML-DSA-65 keypairs x 2 deterministic messages each = 4 full sign + verify cycles
    for (uint kp = 0; kp < 2; kp++) {
        char[params::SEEDBYTES] xi;
        for (uint i = 0; i < params::SEEDBYTES; i++) {
            xi[i] = (char)((kp * 73 + i * 29 + 0x5A) & 0xFF);
        }

        mldsa::keygen_internal(&g_ws, &g_pk[0], &g_sk[0], &xi[0]);
        h = fnv1a64_bytes(h, &g_pk[0], params::CRYPTO_PUBLICKEYBYTES);

        for (uint m_idx = 0; m_idx < 2; m_idx++) {
            char[64] msg;
            uint msglen = 32 + m_idx * 17 + kp * 7;
            for (uint i = 0; i < msglen; i++) {
                msg[i] = (char)((kp * 131 + m_idx * 53 + i * 19 + 0xA3) & 0xFF);
            }

            // Deterministic hedging seed (all-zero = pure deterministic ML-DSA-65)
            char[params::RNDBYTES] rnd;
            for (uint i = 0; i < params::RNDBYTES; i++) rnd[i] = 0;

            mldsa::SignResult sr = mldsa::sign_internal(&g_ws, &g_sig[0], &msg[0], msglen, &rnd[0], &g_sk[0]);
            if (sr.sig_len != params::CRYPTO_BYTES) return 0xDEAD0200;

            // Positive verification MUST succeed
            int v_ok = mldsa::verify_internal(&g_ws, &g_sig[0], sr.sig_len, &msg[0], msglen, &g_pk[0]);
            if (v_ok != 0) return 0xDEAD0300 + (ulong)(kp * 10 + m_idx);

            h = fnv1a64_u64(h, (ulong)sr.rejections);
            h = fnv1a64_bytes(h, &g_sig[0], params::CRYPTO_BYTES);

            // Negative tamper check 1: flip a byte in message -> MUST reject
            msg[msglen >> 1] ^= 0x01;
            int v_bad_msg = mldsa::verify_internal(&g_ws, &g_sig[0], sr.sig_len, &msg[0], msglen, &g_pk[0]);
            msg[msglen >> 1] ^= 0x01;
            if (v_bad_msg == 0) return 0xDEAD0400 + (ulong)(kp * 10 + m_idx);

            // Negative tamper check 2: flip a byte in z vector of signature -> MUST reject
            g_sig[params::CTILDEBYTES + 17] ^= 0x04;
            int v_bad_sig = mldsa::verify_internal(&g_ws, &g_sig[0], sr.sig_len, &msg[0], msglen, &g_pk[0]);
            g_sig[params::CTILDEBYTES + 17] ^= 0x04;
            if (v_bad_sig == 0) return 0xDEAD0500 + (ulong)(kp * 10 + m_idx);

            h = fnv1a64_u64(h, (ulong)(uint)(-v_bad_msg));
            h = fnv1a64_u64(h, (ulong)(uint)(-v_bad_sig));
        }
    }

    return h;
}
