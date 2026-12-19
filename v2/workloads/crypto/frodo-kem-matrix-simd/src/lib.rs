#![no_std]

mod frodo;
mod matrix_simd;

use core::panic::PanicInfo;
use core::ptr::addr_of_mut;
use frodo::{
    frodo_decaps, frodo_encaps, frodo_keygen, FrodoKeypair, BYTES_MU, BYTES_SS, CT_BYTES, PK_BYTES,
};
use matrix_simd::{N, NBAR};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut G_KP: FrodoKeypair = FrodoKeypair {
    pk: [0; PK_BYTES],
    s_seed: [0; BYTES_SS],
    s_mat: [0; N * NBAR],
    pkh: [0; 16],
};
static mut G_CT: [u8; CT_BYTES] = [0; CT_BYTES];

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

fn fnv64_bytes(mut h: u64, data: &[u8]) -> u64 {
    for &b in data {
        h ^= b as u64;
        h = h.wrapping_mul(1099511628211);
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = 0x640f_120d_0640u64;
    let mut h = 14695981039346656037u64;

    unsafe {
        let kp = &mut *addr_of_mut!(G_KP);
        let ct = &mut *addr_of_mut!(G_CT);

        for round in 0..2 {
            let mut seed = [0u8; 48];
            for b in seed.iter_mut() {
                *b = (splitmix64(&mut rng) >> 16) as u8;
            }
            let (k_b0, k_pkh) = frodo_keygen(&seed, kp);
            h ^= (k_b0 as u64) | ((k_pkh as u64) << 16);
            h = h.wrapping_mul(1099511628211);
            h = fnv64_bytes(h, &kp.pk[0..64]);

            let mut mu = [0u8; BYTES_MU];
            for b in mu.iter_mut() {
                *b = (splitmix64(&mut rng) >> 24) as u8;
            }

            let mut ss_enc = [0u8; BYTES_SS];
            let (e_c0, e_ss) = frodo_encaps(&kp.pk, &mu, ct, &mut ss_enc);
            h ^= (e_c0 as u64) | ((e_ss as u64) << 16);
            h = h.wrapping_mul(1099511628211);
            h = fnv64_bytes(h, &ct[round * 32..round * 32 + 64]);

            let mut ss_dec = [0u8; BYTES_SS];
            let (dec_ok, d_ss) = frodo_decaps(kp, ct, &mut ss_dec);
            let ss_match = dec_ok && (ss_enc == ss_dec);
            h ^= (ss_match as u64) | ((d_ss as u64) << 8);
            h = h.wrapping_mul(1099511628211);
            h = fnv64_bytes(h, &ss_dec);

            // Tamper ciphertext and verify implicit rejection (valid == false, ss_bad != ss_enc)
            ct[10] ^= 0x3c;
            let mut ss_bad = [0u8; BYTES_SS];
            let (bad_ok, _) = frodo_decaps(kp, ct, &mut ss_bad);
            let rej_ok = !bad_ok && (ss_bad != ss_enc);
            h ^= rej_ok as u64;
            h = h.wrapping_mul(1099511628211);
        }
    }

    h
}
