use crate::matrix_simd::{
    mul_add_as_plus_e_simd, mul_add_sa_plus_e_simd, mul_add_sb_plus_e, mul_bs_sub,
    sample_matrix_from_bytes, LOGQ, N, NBAR, Q_MASK,
};
use sha3::digest::{ExtendableOutput, Update, XofReader};
use sha3::Shake128;

pub const BYTES_SEED_A: usize = 16;
pub const BYTES_SEED_SE: usize = 32;
pub const BYTES_MU: usize = 16;
pub const BYTES_PKHASH: usize = 16;
pub const BYTES_SS: usize = 16;
pub const PK_BYTES: usize = BYTES_SEED_A + (LOGQ * N * NBAR) / 8; // 16 + 9600 = 9616
pub const CT_BYTES: usize = (LOGQ * NBAR * N) / 8 + (LOGQ * NBAR * NBAR) / 8; // 9600 + 120 = 9720

pub struct FrodoKeypair {
    pub pk: [u8; PK_BYTES],
    pub s_seed: [u8; BYTES_SS],
    pub s_mat: [i16; N * NBAR],
    pub pkh: [u8; BYTES_PKHASH],
}

pub fn pack_15bit(out: &mut [u8], mat: &[i16]) {
    out.fill(0);
    let mut bit_pos = 0usize;
    for &val in mat {
        let v = (val as u16) & Q_MASK;
        for b in 0..LOGQ {
            let bit = ((v >> (LOGQ - 1 - b)) & 1) as u8;
            out[bit_pos >> 3] |= bit << (7 - (bit_pos & 7));
            bit_pos += 1;
        }
    }
}

pub fn unpack_15bit(out: &mut [i16], bytes: &[u8]) {
    let mut bit_pos = 0usize;
    for slot in out.iter_mut() {
        let mut v = 0u16;
        for _ in 0..LOGQ {
            let bit = (bytes[bit_pos >> 3] >> (7 - (bit_pos & 7))) & 1;
            v = (v << 1) | (bit as u16);
            bit_pos += 1;
        }
        *slot = v as i16;
    }
}

fn key_encode(out: &mut [i16; NBAR * NBAR], mu: &[u8; BYTES_MU]) {
    let shift = LOGQ - 2; // 13
    for i in 0..NBAR * NBAR {
        let bit_idx = i * 2;
        let b0 = (mu[bit_idx >> 3] >> (bit_idx & 7)) & 1;
        let b1 = (mu[(bit_idx + 1) >> 3] >> ((bit_idx + 1) & 7)) & 1;
        let val = ((b1 as u16) << 1) | (b0 as u16);
        out[i] = (val << shift) as i16;
    }
}

fn key_decode(mu_out: &mut [u8; BYTES_MU], inp: &[i16; NBAR * NBAR]) {
    mu_out.fill(0);
    let shift = LOGQ - 2;
    let round = 1u16 << (shift - 1);
    for (i, &w) in inp.iter().enumerate() {
        let v = (((w as u16) & Q_MASK).wrapping_add(round) >> shift) & 0x3;
        let bit_idx = i * 2;
        mu_out[bit_idx >> 3] |= ((v & 1) as u8) << (bit_idx & 7);
        mu_out[(bit_idx + 1) >> 3] |= (((v >> 1) & 1) as u8) << ((bit_idx + 1) & 7);
    }
}

#[inline(never)]
pub fn frodo_keygen(seed: &[u8; 48], kp: &mut FrodoKeypair) -> (u16, u32) {
    let s_part = &seed[0..16];
    let seed_se = &seed[16..48];
    let z = &seed[32..48];

    kp.s_seed.copy_from_slice(s_part);

    let mut seed_a = [0u8; BYTES_SEED_A];
    let mut h1 = Shake128::default();
    h1.update(z);
    h1.finalize_xof().read(&mut seed_a);
    kp.pk[0..BYTES_SEED_A].copy_from_slice(&seed_a);

    let mut se_bytes = [0u8; 2 * N * NBAR * 2];
    let mut h2 = Shake128::default();
    h2.update(&[0x5f]);
    h2.update(seed_se);
    h2.finalize_xof().read(&mut se_bytes);

    sample_matrix_from_bytes(&mut kp.s_mat, &se_bytes[0..N * NBAR * 2]);
    let mut e_mat = [0i16; N * NBAR];
    sample_matrix_from_bytes(&mut e_mat, &se_bytes[N * NBAR * 2..]);

    let mut b_mat = e_mat;
    mul_add_as_plus_e_simd(&seed_a, &kp.s_mat, &mut b_mat);
    pack_15bit(&mut kp.pk[BYTES_SEED_A..], &b_mat);

    let mut h3 = Shake128::default();
    h3.update(&kp.pk);
    h3.finalize_xof().read(&mut kp.pkh);

    ((b_mat[0] as u16) & Q_MASK, u32::from_le_bytes([kp.pkh[0], kp.pkh[1], kp.pkh[2], kp.pkh[3]]))
}

#[inline(never)]
pub fn frodo_encaps(
    pk: &[u8; PK_BYTES],
    mu: &[u8; BYTES_MU],
    ct_out: &mut [u8; CT_BYTES],
    ss_out: &mut [u8; BYTES_SS],
) -> (u16, u32) {
    let mut pkh = [0u8; BYTES_PKHASH];
    let mut h1 = Shake128::default();
    h1.update(pk);
    h1.finalize_xof().read(&mut pkh);

    let mut seed_se_k = [0u8; BYTES_SEED_SE + BYTES_SS];
    let mut h2 = Shake128::default();
    h2.update(&pkh);
    h2.update(mu);
    h2.finalize_xof().read(&mut seed_se_k);
    let seed_se = &seed_se_k[0..BYTES_SEED_SE];
    let k_val = &seed_se_k[BYTES_SEED_SE..];

    let mut se_bytes = [0u8; (2 * NBAR * N + NBAR * NBAR) * 2];
    let mut h3 = Shake128::default();
    h3.update(&[0x96]);
    h3.update(seed_se);
    h3.finalize_xof().read(&mut se_bytes);

    let mut sp = [0i16; NBAR * N];
    let mut ep = [0i16; NBAR * N];
    let mut epp = [0i16; NBAR * NBAR];
    let s1 = NBAR * N * 2;
    sample_matrix_from_bytes(&mut sp, &se_bytes[0..s1]);
    sample_matrix_from_bytes(&mut ep, &se_bytes[s1..2 * s1]);
    sample_matrix_from_bytes(&mut epp, &se_bytes[2 * s1..]);

    let mut seed_a = [0u8; BYTES_SEED_A];
    seed_a.copy_from_slice(&pk[0..BYTES_SEED_A]);

    let mut bp = ep;
    mul_add_sa_plus_e_simd(&seed_a, &sp, &mut bp);
    let c1_len = (LOGQ * NBAR * N) / 8;
    pack_15bit(&mut ct_out[0..c1_len], &bp);

    let mut b_mat = [0i16; N * NBAR];
    unpack_15bit(&mut b_mat, &pk[BYTES_SEED_A..]);

    let mut v_mat = epp;
    mul_add_sb_plus_e(&sp, &b_mat, &mut v_mat);
    let mut enc_mu = [0i16; NBAR * NBAR];
    key_encode(&mut enc_mu, mu);
    let mut c_mat = [0i16; NBAR * NBAR];
    for i in 0..NBAR * NBAR {
        c_mat[i] = ((v_mat[i].wrapping_add(enc_mu[i])) as u16 & Q_MASK) as i16;
    }
    pack_15bit(&mut ct_out[c1_len..], &c_mat);

    let mut h4 = Shake128::default();
    h4.update(ct_out);
    h4.update(k_val);
    h4.finalize_xof().read(ss_out);

    ((c_mat[0] as u16) & Q_MASK, u32::from_le_bytes([ss_out[0], ss_out[1], ss_out[2], ss_out[3]]))
}

#[inline(never)]
pub fn frodo_decaps(
    kp: &FrodoKeypair,
    ct: &[u8; CT_BYTES],
    ss_out: &mut [u8; BYTES_SS],
) -> (bool, u32) {
    let c1_len = (LOGQ * NBAR * N) / 8;
    let mut bp = [0i16; NBAR * N];
    let mut c_mat = [0i16; NBAR * NBAR];
    unpack_15bit(&mut bp, &ct[0..c1_len]);
    unpack_15bit(&mut c_mat, &ct[c1_len..]);

    let mut w_mat = [0i16; NBAR * NBAR];
    mul_bs_sub(&c_mat, &bp, &kp.s_mat, &mut w_mat);

    let mut mu_prime = [0u8; BYTES_MU];
    key_decode(&mut mu_prime, &w_mat);

    // Re-encrypt and check ct == ct_prime in constant time (Fujisaki-Okamoto)
    let mut seed_se_k = [0u8; BYTES_SEED_SE + BYTES_SS];
    let mut h1 = Shake128::default();
    h1.update(&kp.pkh);
    h1.update(&mu_prime);
    h1.finalize_xof().read(&mut seed_se_k);
    let seed_se = &seed_se_k[0..BYTES_SEED_SE];
    let k_prime = &seed_se_k[BYTES_SEED_SE..];

    let mut se_bytes = [0u8; (2 * NBAR * N + NBAR * NBAR) * 2];
    let mut h2 = Shake128::default();
    h2.update(&[0x96]);
    h2.update(seed_se);
    h2.finalize_xof().read(&mut se_bytes);

    let mut sp = [0i16; NBAR * N];
    let mut ep = [0i16; NBAR * N];
    let mut epp = [0i16; NBAR * NBAR];
    let s1 = NBAR * N * 2;
    sample_matrix_from_bytes(&mut sp, &se_bytes[0..s1]);
    sample_matrix_from_bytes(&mut ep, &se_bytes[s1..2 * s1]);
    sample_matrix_from_bytes(&mut epp, &se_bytes[2 * s1..]);

    let mut seed_a = [0u8; BYTES_SEED_A];
    seed_a.copy_from_slice(&kp.pk[0..BYTES_SEED_A]);

    let mut bp_chk = ep;
    mul_add_sa_plus_e_simd(&seed_a, &sp, &mut bp_chk);

    let mut b_mat = [0i16; N * NBAR];
    unpack_15bit(&mut b_mat, &kp.pk[BYTES_SEED_A..]);
    let mut v_mat = epp;
    mul_add_sb_plus_e(&sp, &b_mat, &mut v_mat);
    let mut enc_mu = [0i16; NBAR * NBAR];
    key_encode(&mut enc_mu, &mu_prime);
    for i in 0..NBAR * NBAR {
        v_mat[i] = ((v_mat[i].wrapping_add(enc_mu[i])) as u16 & Q_MASK) as i16;
    }

    let mut diff = 0u16;
    for i in 0..NBAR * N {
        diff |= ((bp_chk[i] ^ bp[i]) as u16) & Q_MASK;
    }
    for i in 0..NBAR * NBAR {
        diff |= ((v_mat[i] ^ c_mat[i]) as u16) & Q_MASK;
    }
    let valid = diff == 0;

    // Constant-time select between k_prime and kp.s_seed
    let mask = if valid { 0xFFu8 } else { 0x00u8 };
    let mut k_final = [0u8; BYTES_SS];
    for i in 0..BYTES_SS {
        k_final[i] = (k_prime[i] & mask) | (kp.s_seed[i] & !mask);
    }

    let mut h3 = Shake128::default();
    h3.update(ct);
    h3.update(&k_final);
    h3.finalize_xof().read(ss_out);

    (valid, u32::from_le_bytes([ss_out[0], ss_out[1], ss_out[2], ss_out[3]]))
}
