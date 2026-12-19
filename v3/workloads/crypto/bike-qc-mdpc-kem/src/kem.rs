use crate::gf2x::{sparse_mul_dense, Poly};
use crate::params::{bgf_threshold, D_WEIGHT, NB_ITER, R_BITS, R_BYTES, TAU, T_ERR};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha20Rng;
use sha3::digest::{ExtendableOutput, Update, XofReader};
use sha3::{Sha3_384, Shake256};

#[link(wasm_import_module = "bgf_hints")]
extern "C" {
    fn bgf_flip_pass(
        upc_ptr: *const u8,
        e_ptr: *mut u8,
        black_ptr: *mut u8,
        gray_ptr: *mut u8,
        thresh: i32,
        tau: i32,
        record_masks: i32,
    ) -> i32;

    fn bgf_masked_pass(
        upc_ptr: *const u8,
        e_ptr: *mut u8,
        mask_ptr: *const u8,
        thresh: i32,
    ) -> i32;

    fn bgf_syndrome_converged(s_words_ptr: *const u64) -> i32;
}

pub struct BikeKeyPair {
    pub h0_idx: [u16; D_WEIGHT],
    pub h1_idx: [u16; D_WEIGHT],
    pub pk_h: Poly,
    pub sigma: [u8; 32],
}

pub struct BikeCiphertext {
    pub c0: Poly,
    pub c1: [u8; 32],
}

fn sample_sparse_weight_indices(rng: &mut ChaCha20Rng, out: &mut [u16]) {
    let mut used = [false; R_BITS];
    let mut count = 0usize;
    while count < out.len() {
        let cand = (rng.next_u32() as usize) % R_BITS;
        if !used[cand] {
            used[cand] = true;
            out[count] = cand as u16;
            count += 1;
        }
    }
    out.sort_unstable();
}

fn derive_error_from_m(m: &[u8; 32]) -> (Poly, Poly) {
    let mut xof = Shake256::default();
    xof.update(b"BIKE-L1-H-ERROR");
    xof.update(m);
    let mut reader = xof.finalize_xof();

    let mut seed = [0u8; 32];
    reader.read(&mut seed);
    let mut rng = ChaCha20Rng::from_seed(seed);

    let mut used = [false; 2 * R_BITS];
    let mut e0 = Poly::zero();
    let mut e1 = Poly::zero();
    let mut count = 0usize;
    while count < T_ERR {
        let pos = (rng.next_u32() as usize) % (2 * R_BITS);
        if !used[pos] {
            used[pos] = true;
            if pos < R_BITS {
                e0.set_bit(pos);
            } else {
                e1.set_bit(pos - R_BITS);
            }
            count += 1;
        }
    }
    (e0, e1)
}

fn hash_l(e0: &Poly, e1: &Poly) -> [u8; 32] {
    let mut b0 = [0u8; R_BYTES];
    let mut b1 = [0u8; R_BYTES];
    e0.to_bytes(&mut b0);
    e1.to_bytes(&mut b1);

    let mut hasher = Sha3_384::default();
    sha3::Digest::update(&mut hasher, b"BIKE-L1-L");
    sha3::Digest::update(&mut hasher, &b0);
    sha3::Digest::update(&mut hasher, &b1);
    let digest = sha3::Digest::finalize(hasher);
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest[..32]);
    out
}

fn hash_k(m: &[u8; 32], c0: &Poly, c1: &[u8; 32]) -> [u8; 32] {
    let mut c0_bytes = [0u8; R_BYTES];
    c0.to_bytes(&mut c0_bytes);
    let mut hasher = blake3::Hasher::new();
    hasher.update(b"BIKE-L1-K");
    hasher.update(m);
    hasher.update(&c0_bytes);
    hasher.update(c1);
    *hasher.finalize().as_bytes()
}

pub fn keygen(seed: [u8; 32]) -> Option<BikeKeyPair> {
    let mut rng = ChaCha20Rng::from_seed(seed);
    let mut h0_idx = [0u16; D_WEIGHT];
    let mut h1_idx = [0u16; D_WEIGHT];
    sample_sparse_weight_indices(&mut rng, &mut h0_idx);
    sample_sparse_weight_indices(&mut rng, &mut h1_idx);

    let h0 = Poly::from_sparse(&h0_idx);
    let h1 = Poly::from_sparse(&h1_idx);
    let h0_inv = h0.invert_itoh_tsujii();

    // Verify h0 * h0_inv == 1 in GF(2)[x]/(x^R - 1)
    let check = h0.mul(&h0_inv);
    if check.w != Poly::one().w {
        return None;
    }

    let pk_h = h1.mul(&h0_inv);
    let mut sigma = [0u8; 32];
    rng.fill_bytes(&mut sigma);

    Some(BikeKeyPair {
        h0_idx,
        h1_idx,
        pk_h,
        sigma,
    })
}

pub fn encaps(pk_h: &Poly, m: [u8; 32]) -> (BikeCiphertext, [u8; 32]) {
    let (e0, e1) = derive_error_from_m(&m);
    let c0 = e0.add(&e1.mul(pk_h));
    let l_mask = hash_l(&e0, &e1);
    let mut c1 = [0u8; 32];
    for i in 0..32 {
        c1[i] = m[i] ^ l_mask[i];
    }
    let ss = hash_k(&m, &c0, &c1);
    (BikeCiphertext { c0, c1 }, ss)
}

fn expand_syndrome_dup(s: &Poly, dup: &mut [u8; 2 * R_BITS]) {
    for i in 0..R_BITS {
        let b = s.get_bit(i);
        dup[i] = b;
        dup[i + R_BITS] = b;
    }
}

fn compute_upc(s_dup: &[u8; 2 * R_BITS], sparse: &[u16; D_WEIGHT], upc: &mut [u8; R_BITS]) {
    upc.fill(0);
    for &p in sparse {
        let off = p as usize;
        let src = &s_dup[off..off + R_BITS];
        for j in 0..R_BITS {
            upc[j] += src[j];
        }
    }
}

fn bytes_to_poly(bytes: &[u8; R_BITS]) -> Poly {
    let mut p = Poly::zero();
    for i in 0..R_BITS {
        if (bytes[i] & 1) != 0 {
            p.set_bit(i);
        }
    }
    p
}

fn recompute_syndrome(
    s_init: &Poly,
    e0_bytes: &[u8; R_BITS],
    e1_bytes: &[u8; R_BITS],
    h0_idx: &[u16; D_WEIGHT],
    h1_idx: &[u16; D_WEIGHT],
) -> (Poly, Poly, Poly) {
    let e0 = bytes_to_poly(e0_bytes);
    let e1 = bytes_to_poly(e1_bytes);
    let mut s = s_init.clone();
    s.add_assign(&sparse_mul_dense(&e0, h0_idx));
    s.add_assign(&sparse_mul_dense(&e1, h1_idx));
    (s, e0, e1)
}

pub fn bgf_decode(
    s_init: &Poly,
    h0_idx: &[u16; D_WEIGHT],
    h1_idx: &[u16; D_WEIGHT],
) -> (bool, Poly, Poly, usize) {
    let mut e0_bytes = [0u8; R_BITS];
    let mut e1_bytes = [0u8; R_BITS];
    let mut black0 = [0u8; R_BITS];
    let mut black1 = [0u8; R_BITS];
    let mut gray0 = [0u8; R_BITS];
    let mut gray1 = [0u8; R_BITS];
    let mut upc0 = [0u8; R_BITS];
    let mut upc1 = [0u8; R_BITS];
    let mut s_dup = [0u8; 2 * R_BITS];

    let mut s_cur = s_init.clone();
    let mut total_flips = 0usize;
    let masked_thresh = ((D_WEIGHT as i32) + 1) / 2 + 1; // 37

    for iter in 0..NB_ITER {
        let wt = unsafe { bgf_syndrome_converged(s_cur.w.as_ptr()) } as usize;
        if wt == 0 {
            let e0 = bytes_to_poly(&e0_bytes);
            let e1 = bytes_to_poly(&e1_bytes);
            return (true, e0, e1, total_flips);
        }

        expand_syndrome_dup(&s_cur, &mut s_dup);
        compute_upc(&s_dup, h0_idx, &mut upc0);
        compute_upc(&s_dup, h1_idx, &mut upc1);

        let thresh = bgf_threshold(wt) as i32;
        let rec = if iter == 0 { 1 } else { 0 };
        total_flips += unsafe {
            bgf_flip_pass(
                upc0.as_ptr(),
                e0_bytes.as_mut_ptr(),
                black0.as_mut_ptr(),
                gray0.as_mut_ptr(),
                thresh,
                TAU as i32,
                rec,
            ) as usize
        };
        total_flips += unsafe {
            bgf_flip_pass(
                upc1.as_ptr(),
                e1_bytes.as_mut_ptr(),
                black1.as_mut_ptr(),
                gray1.as_mut_ptr(),
                thresh,
                TAU as i32,
                rec,
            ) as usize
        };

        let (s_next, e0, e1) = recompute_syndrome(s_init, &e0_bytes, &e1_bytes, h0_idx, h1_idx);
        s_cur = s_next;
        let wt_after = unsafe { bgf_syndrome_converged(s_cur.w.as_ptr()) };
        if wt_after == 0 {
            return (true, e0, e1, total_flips);
        }

        if iter == 0 {
            // Masked Black pass
            expand_syndrome_dup(&s_cur, &mut s_dup);
            compute_upc(&s_dup, h0_idx, &mut upc0);
            compute_upc(&s_dup, h1_idx, &mut upc1);
            total_flips += unsafe {
                bgf_masked_pass(
                    upc0.as_ptr(),
                    e0_bytes.as_mut_ptr(),
                    black0.as_ptr(),
                    masked_thresh,
                ) as usize
            };
            total_flips += unsafe {
                bgf_masked_pass(
                    upc1.as_ptr(),
                    e1_bytes.as_mut_ptr(),
                    black1.as_ptr(),
                    masked_thresh,
                ) as usize
            };

            let (s_b, eb0, eb1) =
                recompute_syndrome(s_init, &e0_bytes, &e1_bytes, h0_idx, h1_idx);
            s_cur = s_b;
            if unsafe { bgf_syndrome_converged(s_cur.w.as_ptr()) } == 0 {
                return (true, eb0, eb1, total_flips);
            }

            // Masked Gray pass
            expand_syndrome_dup(&s_cur, &mut s_dup);
            compute_upc(&s_dup, h0_idx, &mut upc0);
            compute_upc(&s_dup, h1_idx, &mut upc1);
            total_flips += unsafe {
                bgf_masked_pass(
                    upc0.as_ptr(),
                    e0_bytes.as_mut_ptr(),
                    gray0.as_ptr(),
                    masked_thresh,
                ) as usize
            };
            total_flips += unsafe {
                bgf_masked_pass(
                    upc1.as_ptr(),
                    e1_bytes.as_mut_ptr(),
                    gray1.as_ptr(),
                    masked_thresh,
                ) as usize
            };

            let (s_g, eg0, eg1) =
                recompute_syndrome(s_init, &e0_bytes, &e1_bytes, h0_idx, h1_idx);
            s_cur = s_g;
            if unsafe { bgf_syndrome_converged(s_cur.w.as_ptr()) } == 0 {
                return (true, eg0, eg1, total_flips);
            }
        }
    }

    let e0 = bytes_to_poly(&e0_bytes);
    let e1 = bytes_to_poly(&e1_bytes);
    let ok = unsafe { bgf_syndrome_converged(s_cur.w.as_ptr()) } == 0;
    (ok, e0, e1, total_flips)
}

pub fn decaps(kp: &BikeKeyPair, ct: &BikeCiphertext) -> (bool, [u8; 32], usize) {
    let syndrome = sparse_mul_dense(&ct.c0, &kp.h0_idx);
    let (decoded, e0, e1, flips) = bgf_decode(&syndrome, &kp.h0_idx, &kp.h1_idx);

    if decoded && (e0.weight() + e1.weight() == T_ERR) {
        let l_mask = hash_l(&e0, &e1);
        let mut m_rec = [0u8; 32];
        for i in 0..32 {
            m_rec[i] = ct.c1[i] ^ l_mask[i];
        }
        let (e0_chk, e1_chk) = derive_error_from_m(&m_rec);
        if e0_chk.w == e0.w && e1_chk.w == e1.w {
            return (true, hash_k(&m_rec, &ct.c0, &ct.c1), flips);
        }
    }
    // Implicit rejection using sigma
    (false, hash_k(&kp.sigma, &ct.c0, &ct.c1), flips)
}
