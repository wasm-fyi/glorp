mod bigint;
mod crt;
mod ntt;

use bigint::{add_limbs, ntt_multiply_limbs, sub_limbs};
use num_bigint::BigUint;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh3::xxh3_64;

fn random_limbs(rng: &mut ChaCha8Rng, count: usize) -> Vec<u32> {
    let mut limbs = Vec::with_capacity(count);
    for _ in 0..count {
        limbs.push(rng.next_u32());
    }
    if let Some(last) = limbs.last_mut() {
        *last |= 1;
    }
    limbs
}

fn limbs_hash(limbs: &[u32]) -> u64 {
    let bytes = unsafe {
        core::slice::from_raw_parts(
            limbs.as_ptr() as *const u8,
            limbs.len() * core::mem::size_of::<u32>(),
        )
    };
    xxh3_64(bytes)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = ChaCha8Rng::seed_from_u64(0x4E54_5436_344B_4249);
    let mut acc_hashes = Vec::<u64>::with_capacity(16);

    // 1. Exact golden-oracle verification against num_bigint::BigUint on 4K-bit and 16K-bit operands
    for &n_limbs in &[128usize, 512usize] {
        let a_limbs = random_limbs(&mut rng, n_limbs);
        let b_limbs = random_limbs(&mut rng, n_limbs);
        let prod_ntt = ntt_multiply_limbs(&a_limbs, &b_limbs);

        let a_big = BigUint::new(a_limbs);
        let b_big = BigUint::new(b_limbs);
        let prod_ref = (&a_big * &b_big).to_u32_digits();
        if prod_ntt != prod_ref {
            return 0xDEAD_0001;
        }
        acc_hashes.push(limbs_hash(&prod_ntt));
    }

    // 2. 64K-bit (2048 x 32-bit limbs = 65,536 bits) integer multiplications (4096-point dual NTT + CRT)
    let x_64k = random_limbs(&mut rng, 2048);
    let y_64k = random_limbs(&mut rng, 2048);
    let z_64k = random_limbs(&mut rng, 2048);

    // Verify commutativity: X * Y == Y * X
    let xy = ntt_multiply_limbs(&x_64k, &y_64k);
    let yx = ntt_multiply_limbs(&y_64k, &x_64k);
    if xy != yx {
        return 0xDEAD_0002;
    }
    acc_hashes.push(limbs_hash(&xy));

    // Verify distributivity on 64K-bit operands: (X + Y) * Z == X * Z + Y * Z
    let x_plus_y = add_limbs(&x_64k, &y_64k);
    let lhs = ntt_multiply_limbs(&x_plus_y, &z_64k);
    let xz = ntt_multiply_limbs(&x_64k, &z_64k);
    let yz = ntt_multiply_limbs(&y_64k, &z_64k);
    let rhs = add_limbs(&xz, &yz);
    if lhs != rhs {
        return 0xDEAD_0003;
    }
    acc_hashes.push(limbs_hash(&lhs));

    // Verify difference-of-squares identity: (X + Y)^2 - (X - Y)^2 == 4 * X * Y
    // Ensure a >= b for sub_limbs
    let (big, small) = if x_64k.iter().rev().cmp(y_64k.iter().rev()).is_ge() {
        (&x_64k, &y_64k)
    } else {
        (&y_64k, &x_64k)
    };
    let diff = sub_limbs(big, small);
    let sum_sq = ntt_multiply_limbs(&x_plus_y, &x_plus_y);
    let diff_sq = ntt_multiply_limbs(&diff, &diff);
    let four_xy_ntt = sub_limbs(&sum_sq, &diff_sq);
    let two_xy = add_limbs(&xy, &xy);
    let four_xy_ref = add_limbs(&two_xy, &two_xy);
    if four_xy_ntt != four_xy_ref {
        return 0xDEAD_0004;
    }
    acc_hashes.push(limbs_hash(&four_xy_ntt));

    // 3. 128K-bit (4096-limb -> 8192-point dual NTT + CRT) squaring & BigUint cross-check
    let w_128k = random_limbs(&mut rng, 4096);
    let w_sq = ntt_multiply_limbs(&w_128k, &w_128k);
    let w_big = BigUint::new(w_128k);
    let w_sq_ref = (&w_big * &w_big).to_u32_digits();
    if w_sq != w_sq_ref {
        return 0xDEAD_0005;
    }
    acc_hashes.push(limbs_hash(&w_sq));

    let out_bytes = unsafe {
        core::slice::from_raw_parts(
            acc_hashes.as_ptr() as *const u8,
            acc_hashes.len() * core::mem::size_of::<u64>(),
        )
    };
    xxh3_64(out_bytes)
}
