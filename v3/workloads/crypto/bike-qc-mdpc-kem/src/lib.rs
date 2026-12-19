mod gf2x;
mod kem;
mod params;

use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc = 0x9e3779b97f4a7c15u64;

    for round in 0..3u64 {
        let mut key_seed = [0u8; 32];
        for i in 0..32 {
            key_seed[i] = ((round * 73 + (i as u64) * 29 + 0xA5) & 0xFF) as u8;
        }

        let kp = match kem::keygen(key_seed) {
            Some(k) => k,
            None => return 0xBAD0_0001u64 ^ round,
        };

        for msg_idx in 0..3u64 {
            let mut m = [0u8; 32];
            for i in 0..32 {
                m[i] = ((round * 131 + msg_idx * 41 + (i as u64) * 17 + 0x3C) & 0xFF) as u8;
            }

            let (ct, ss_enc) = kem::encaps(&kp.pk_h, m);
            let (ok, ss_dec, flips) = kem::decaps(&kp, &ct);
            if !ok || ss_enc != ss_dec {
                return 0xBAD0_0002u64 ^ (round << 8) ^ msg_idx;
            }

            acc ^= xxh3_64(&ss_dec).wrapping_add((flips as u64) << 16);
            acc = acc.rotate_left(13).wrapping_mul(0xbf58476d1ce4e5b9);
        }

        // Verify implicit rejection on corrupted ciphertext
        let mut bad_ct = kem::encaps(&kp.pk_h, [0x5Au8; 32]).0;
        bad_ct.c0.w[0] ^= 0xFFFF_FFFF_FFFF_FFFFu64;
        bad_ct.c0.w[10] ^= 0xFFFF_FFFF_FFFF_FFFFu64;
        let (ok_bad, ss_bad, _) = kem::decaps(&kp, &bad_ct);
        if ok_bad {
            return 0xBAD0_0003u64 ^ round;
        }
        acc ^= xxh3_64(&ss_bad);
        acc = acc.rotate_left(7).wrapping_mul(0x94d049bb133111eb);
    }

    acc
}
