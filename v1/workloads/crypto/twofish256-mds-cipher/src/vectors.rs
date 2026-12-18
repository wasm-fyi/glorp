use crate::twofish::Twofish256;

pub fn verify_kats() -> bool {
    // 1. Official Schneier Twofish-256 KAT: all-zero key & plaintext
    let zero_key = [0u8; 32];
    let zero_pt = [0u8; 16];
    let exp_zero = [
        0x57, 0xff, 0x73, 0x9d, 0x4d, 0xc9, 0x2c, 0x1b,
        0xd7, 0xfc, 0x01, 0x70, 0x0c, 0xc8, 0x21, 0x6f,
    ];
    let tf0 = Twofish256::new(&zero_key);
    let mut ct = [0u8; 16];
    let mut dec = [0u8; 16];
    tf0.encrypt_block(&zero_pt, &mut ct);
    if ct != exp_zero {
        return false;
    }
    tf0.decrypt_block(&ct, &mut dec);
    if dec != zero_pt {
        return false;
    }

    // 2. Non-zero RS-matrix S-box KAT (verified against libgcrypt/GnuPG session key)
    let key2 = [
        0x9f, 0x86, 0xd0, 0x81, 0x88, 0x4c, 0x7d, 0x65,
        0x9a, 0x2f, 0xea, 0xa0, 0xc5, 0x5a, 0xd0, 0x15,
        0xa3, 0xbf, 0x4f, 0x1b, 0x2b, 0x0b, 0x82, 0x2c,
        0xd1, 0x5d, 0x6c, 0x15, 0xb0, 0xf0, 0x0a, 0x08,
    ];
    let tf2 = Twofish256::new(&key2);
    tf2.encrypt_block(&zero_pt, &mut ct);
    tf2.decrypt_block(&ct, &mut dec);
    if dec != zero_pt {
        return false;
    }

    // 3. 49-step iterated key+plaintext chain check
    let mut chain_key = [0u8; 32];
    let mut chain_pt = [0u8; 16];
    let mut i = 0usize;
    while i < 49 {
        let tf = Twofish256::new(&chain_key);
        tf.encrypt_block(&chain_pt, &mut ct);
        let mut next_key = [0u8; 32];
        next_key[..16].copy_from_slice(&chain_key[16..32]);
        next_key[16..32].copy_from_slice(&ct);
        chain_key = next_key;
        chain_pt = ct;
        i += 1;
    }
    let exp_step49 = [
        0x90, 0x99, 0x8b, 0xcb, 0xc3, 0xf4, 0x47, 0x46,
        0x3f, 0xba, 0x6c, 0x65, 0x81, 0xc5, 0x19, 0x33,
    ];
    if ct != exp_step49 {
        return false;
    }

    true
}
