#![no_std]

mod chacha20;
mod poly1305;

use chacha20::{chacha20_xor, poly1305_key_gen};
use core::panic::PanicInfo;
use poly1305::{constant_time_eq_16, Poly1305};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

#[inline(always)]
fn write_u64_le(out: &mut [u8; 8], val: u64) {
    let mut i = 0usize;
    while i < 8 {
        out[i] = ((val >> (i * 8)) & 0xff) as u8;
        i += 1;
    }
}

fn compute_aead_tag(
    key: &[u8; 32],
    nonce: &[u8; 12],
    aad: &[u8],
    ciphertext: &[u8],
) -> [u8; 16] {
    let otk = poly1305_key_gen(key, nonce);
    let mut mac = Poly1305::new(&otk);
    mac.update(aad);
    mac.pad16();
    mac.update(ciphertext);
    mac.pad16();

    let mut len_block = [0u8; 16];
    let mut aad_len_le = [0u8; 8];
    let mut ct_len_le = [0u8; 8];
    write_u64_le(&mut aad_len_le, aad.len() as u64);
    write_u64_le(&mut ct_len_le, ciphertext.len() as u64);

    let mut i = 0usize;
    while i < 8 {
        len_block[i] = aad_len_le[i];
        len_block[8 + i] = ct_len_le[i];
        i += 1;
    }
    mac.update(&len_block);
    mac.finalize()
}

pub fn aead_encrypt(
    key: &[u8; 32],
    nonce: &[u8; 12],
    aad: &[u8],
    plaintext: &[u8],
    ciphertext_out: &mut [u8],
) -> [u8; 16] {
    chacha20_xor(key, 1, nonce, plaintext, ciphertext_out);
    compute_aead_tag(key, nonce, aad, &ciphertext_out[..plaintext.len()])
}

pub fn aead_decrypt(
    key: &[u8; 32],
    nonce: &[u8; 12],
    aad: &[u8],
    ciphertext: &[u8],
    tag: &[u8; 16],
    plaintext_out: &mut [u8],
) -> bool {
    let expected = compute_aead_tag(key, nonce, aad, ciphertext);
    if !constant_time_eq_16(&expected, tag) {
        return false;
    }
    chacha20_xor(key, 1, nonce, ciphertext, plaintext_out);
    true
}

#[inline(always)]
fn fnv1a_update(mut h: u64, data: &[u8]) -> u64 {
    let mut i = 0usize;
    while i < data.len() {
        h ^= data[i] as u64;
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
        i += 1;
    }
    h
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn fill_deterministic(buf: &mut [u8], state: &mut u64) {
    let mut i = 0usize;
    let mut word = 0u64;
    while i < buf.len() {
        if (i & 7) == 0 {
            word = splitmix64(state);
        }
        buf[i] = (word & 0xff) as u8;
        word >>= 8;
        i += 1;
    }
}

/// Self-check against RFC 8439 Section 2.8.2 test vector ("Sunscreen").
fn verify_rfc8439_vector() -> bool {
    let key: [u8; 32] = [
        0x80, 0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
        0x88, 0x89, 0x8a, 0x8b, 0x8c, 0x8d, 0x8e, 0x8f,
        0x90, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97,
        0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0x9f,
    ];
    let nonce: [u8; 12] = [
        0x07, 0x00, 0x00, 0x00, 0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47,
    ];
    let aad: [u8; 12] = [
        0x50, 0x51, 0x52, 0x53, 0xc0, 0xc1, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7,
    ];
    let pt = b"Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";
    let expected_tag: [u8; 16] = [
        0x1a, 0xe1, 0x0b, 0x59, 0x4f, 0x09, 0xe2, 0x6a,
        0x7e, 0x90, 0x2e, 0xcb, 0xd0, 0x60, 0x06, 0x91,
    ];
    let expected_ct_prefix: [u8; 16] = [
        0xd3, 0x1a, 0x8d, 0x34, 0x64, 0x8e, 0x60, 0xdb,
        0x7b, 0x86, 0xaf, 0xbc, 0x53, 0xef, 0x7e, 0xc2,
    ];

    let mut ct = [0u8; 114];
    let mut dec = [0u8; 114];
    let tag = aead_encrypt(&key, &nonce, &aad, pt, &mut ct);
    if !constant_time_eq_16(&tag, &expected_tag) {
        return false;
    }
    let mut i = 0usize;
    while i < 16 {
        if ct[i] != expected_ct_prefix[i] {
            return false;
        }
        i += 1;
    }
    if !aead_decrypt(&key, &nonce, &aad, &ct, &tag, &mut dec) {
        return false;
    }
    let mut j = 0usize;
    while j < pt.len() {
        if dec[j] != pt[j] {
            return false;
        }
        j += 1;
    }
    true
}

const MAX_PACKET: usize = 1024;
const MAX_AAD: usize = 96;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_rfc8439_vector() {
        return 0xDEAD_8439_0000_0001;
    }

    let packet_lens: [usize; 16] = [
        0, 1, 15, 16, 17, 63, 64, 65, 114, 191, 256, 383, 512, 700, 899, 1024,
    ];
    let aad_lens: [usize; 16] = [
        0, 12, 16, 1, 31, 32, 33, 48, 12, 64, 0, 77, 19, 85, 96, 24,
    ];

    let mut rng: u64 = 0x517c_c1b7_2722_0a95;
    let mut key = [0u8; 32];
    let mut nonce = [0u8; 12];
    let mut aad = [0u8; MAX_AAD];
    let mut pt = [0u8; MAX_PACKET];
    let mut ct = [0u8; MAX_PACKET];
    let mut dec = [0u8; MAX_PACKET];

    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    let mut verified_count: u64 = 0;
    let mut rejected_tampered: u64 = 0;

    // 4 key epochs x 16 packets = 64 full encrypt+auth+decrypt+verify cycles
    let mut epoch = 0usize;
    while epoch < 4 {
        fill_deterministic(&mut key, &mut rng);

        let mut pkt = 0usize;
        while pkt < 16 {
            fill_deterministic(&mut nonce, &mut rng);
            let a_len = aad_lens[pkt];
            let p_len = packet_lens[pkt];

            fill_deterministic(&mut aad[..a_len], &mut rng);
            fill_deterministic(&mut pt[..p_len], &mut rng);

            let tag = aead_encrypt(&key, &nonce, &aad[..a_len], &pt[..p_len], &mut ct[..p_len]);

            // Zero out decrypt buffer before decrypting
            let mut z = 0usize;
            while z < p_len {
                dec[z] = 0x5a;
                z += 1;
            }

            let ok = aead_decrypt(
                &key,
                &nonce,
                &aad[..a_len],
                &ct[..p_len],
                &tag,
                &mut dec[..p_len],
            );
            if !ok {
                return 0xDEAD_8439_0000_0002;
            }

            // Verify exact plaintext recovery
            let mut i = 0usize;
            while i < p_len {
                if dec[i] != pt[i] {
                    return 0xDEAD_8439_0000_0003;
                }
                i += 1;
            }
            verified_count += 1;

            // Negative verification on every 4th packet: flip 1 bit in tag and confirm rejection
            if (pkt & 3) == 3 {
                let mut bad_tag = tag;
                bad_tag[pkt & 15] ^= 0x01;
                if aead_decrypt(
                    &key,
                    &nonce,
                    &aad[..a_len],
                    &ct[..p_len],
                    &bad_tag,
                    &mut dec[..p_len],
                ) {
                    return 0xDEAD_8439_0000_0004;
                }
                rejected_tampered += 1;
            }

            hash = fnv1a_update(hash, &ct[..p_len]);
            hash = fnv1a_update(hash, &tag);
            hash = fnv1a_update(hash, &pt[..p_len]);

            pkt += 1;
        }
        epoch += 1;
    }

    hash ^ (verified_count.wrapping_shl(32)) ^ rejected_tampered
}
