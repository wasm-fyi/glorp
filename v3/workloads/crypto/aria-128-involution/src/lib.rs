mod aria;

use aria::{diff_layer, AriaKey, TABLES};
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "aria_hint")]
extern "C" {
    fn aria_xor_block_hinted(dst: *mut u8, src: *const u8, rem: u32) -> i32;
    fn aria_verify_equal_hinted(a: *const u8, b: *const u8, len: u32) -> i32;
}

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn cbc_encrypt_pkcs7(key: &AriaKey, iv: &[u8; 16], pt: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(((pt.len() / 16) + 1) * 16);
    let mut chain = *iv;
    let mut pos = 0usize;

    while pos + 16 <= pt.len() {
        let mut blk = chain;
        unsafe {
            aria_xor_block_hinted(blk.as_mut_ptr(), pt[pos..].as_ptr(), 16);
        }
        chain = key.crypt_block(&blk);
        out.extend_from_slice(&chain);
        pos += 16;
    }

    // Final PKCS#7 padded block (0..15 remaining bytes)
    let rem = pt.len() - pos;
    let mut blk = chain;
    unsafe {
        aria_xor_block_hinted(
            blk.as_mut_ptr(),
            if rem > 0 { pt[pos..].as_ptr() } else { blk.as_ptr() },
            rem as u32,
        );
    }
    chain = key.crypt_block(&blk);
    out.extend_from_slice(&chain);
    out
}

fn cbc_decrypt_pkcs7(key: &AriaKey, iv: &[u8; 16], ct: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(ct.len());
    let mut prev = *iv;
    for chunk in ct.chunks_exact(16) {
        let mut cblk = [0u8; 16];
        cblk.copy_from_slice(chunk);
        let mut plain = key.crypt_block(&cblk);
        unsafe {
            aria_xor_block_hinted(plain.as_mut_ptr(), prev.as_ptr(), 16);
        }
        out.extend_from_slice(&plain);
        prev = cblk;
    }
    let pad = *out.last().unwrap_or(&0) as usize;
    if pad == 0 || pad > 16 || pad > out.len() {
        core::arch::wasm32::unreachable();
    }
    out.truncate(out.len() - pad);
    out
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // 1) Verify S-box inverses and diffusion matrix involution property
    for i in 0..256usize {
        if TABLES.x1[TABLES.s1[i] as usize] != i as u8
            || TABLES.x2[TABLES.s2[i] as usize] != i as u8
        {
            core::arch::wasm32::unreachable();
        }
    }
    let probe: [u8; 16] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15];
    if diff_layer(&diff_layer(&probe)) != probe {
        core::arch::wasm32::unreachable();
    }

    // 2) Verify official RFC 5794 Appendix A.1 (ARIA-128) & Appendix A.3 (ARIA-256) test vectors
    let k128: [u8; 16] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15];
    let pt_vec: [u8; 16] = [
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
        0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff,
    ];
    let expected_128: [u8; 16] = [
        0xd7, 0x18, 0xfb, 0xd6, 0xab, 0x64, 0x4c, 0x73,
        0x9d, 0xa9, 0x5f, 0x3b, 0xe6, 0x45, 0x17, 0x78,
    ];
    let enc128 = AriaKey::expand_128(&k128, false);
    let dec128 = AriaKey::expand_128(&k128, true);
    let ct128 = enc128.crypt_block(&pt_vec);
    if unsafe { aria_verify_equal_hinted(ct128.as_ptr(), expected_128.as_ptr(), 16) } == 0 {
        core::arch::wasm32::unreachable();
    }
    if dec128.crypt_block(&ct128) != pt_vec {
        core::arch::wasm32::unreachable();
    }

    let k256: [u8; 32] = [
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
        0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
        0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f,
    ];
    let expected_256: [u8; 16] = [
        0xf9, 0x2b, 0xd7, 0xc7, 0x9f, 0xb7, 0x2e, 0x2f,
        0x2b, 0x8f, 0x80, 0xc1, 0x97, 0x2d, 0x24, 0xfc,
    ];
    let enc256 = AriaKey::expand_256(&k256, false);
    let dec256 = AriaKey::expand_256(&k256, true);
    let ct256 = enc256.crypt_block(&pt_vec);
    if unsafe { aria_verify_equal_hinted(ct256.as_ptr(), expected_256.as_ptr(), 16) } == 0 {
        core::arch::wasm32::unreachable();
    }
    if dec256.crypt_block(&ct256) != pt_vec {
        core::arch::wasm32::unreachable();
    }

    // 3) CBC encryption/decryption over multi-KiB deterministic payloads
    let mut rng = 0x4152_4941_3132_3849u64;
    let mut digest = 0x811c_9dc5_0000_0000u64;
    let lengths = [256usize, 1024usize, 4096usize, 4109usize];

    for (round, &len) in lengths.iter().enumerate() {
        let mut key16 = [0u8; 16];
        let mut key32 = [0u8; 32];
        let mut iv = [0u8; 16];
        for b in key16.iter_mut() {
            *b = splitmix64(&mut rng) as u8;
        }
        for b in key32.iter_mut() {
            *b = splitmix64(&mut rng) as u8;
        }
        for b in iv.iter_mut() {
            *b = splitmix64(&mut rng) as u8;
        }

        let mut pt = vec![0u8; len];
        for b in pt.iter_mut() {
            *b = splitmix64(&mut rng) as u8;
        }

        let ek = if (round & 1) == 0 {
            AriaKey::expand_128(&key16, false)
        } else {
            AriaKey::expand_256(&key32, false)
        };
        let dk = if (round & 1) == 0 {
            AriaKey::expand_128(&key16, true)
        } else {
            AriaKey::expand_256(&key32, true)
        };

        let ct = cbc_encrypt_pkcs7(&ek, &iv, &pt);
        let rec = cbc_decrypt_pkcs7(&dk, &iv, &ct);
        let ok = unsafe { aria_verify_equal_hinted(rec.as_ptr(), pt.as_ptr(), len as u32) };
        if ok == 0 || rec.len() != pt.len() {
            core::arch::wasm32::unreachable();
        }
        digest = xxh64(&ct, digest ^ (ok as u64));
    }

    digest
}
