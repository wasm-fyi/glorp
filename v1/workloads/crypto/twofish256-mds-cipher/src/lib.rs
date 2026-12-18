#![no_std]

mod modes;
mod tables;
mod twofish;
mod vectors;

use core::panic::PanicInfo;
use twofish::Twofish256;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline(always)]
fn fnv1a64(mut h: u64, data: &[u8]) -> u64 {
    let mut i = 0usize;
    while i < data.len() {
        h ^= data[i] as u64;
        h = h.wrapping_mul(0x1000_0000_01b3);
        i += 1;
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !vectors::verify_kats() {
        return 0xDEAD_0003_0000_0001;
    }

    let mut checksum: u64 = 0xcbf2_9ce4_8422_2325;
    let mut key = [0u8; 32];
    let mut iv = [0u8; 16];
    let mut pt = [0u8; 512];
    let mut ct_cbc = [0u8; 512];
    let mut ct_ctr = [0u8; 512];
    let mut dec = [0u8; 512];
    let mut tag = [0u8; 16];

    let mut round = 0usize;
    while round < 32 {
        let mut i = 0usize;
        while i < 32 {
            key[i] = ((round * 37 + i * 19 + 11) & 0xff) as u8;
            i += 1;
        }
        let mut j = 0usize;
        while j < 16 {
            iv[j] = ((round * 29 + j * 13 + 7) & 0xff) as u8;
            j += 1;
        }

        let len = 64 + ((round * 16) % 448);
        let mut k = 0usize;
        while k < len {
            pt[k] = ((k * 67 + round * 41 + 3) ^ (k >> 2)) as u8;
            k += 1;
        }

        let cipher = Twofish256::new(&key);
        modes::cbc_encrypt(&cipher, &iv, &pt[..len], &mut ct_cbc[..len]);
        modes::cbc_decrypt(&cipher, &iv, &ct_cbc[..len], &mut dec[..len]);
        if dec[..len] != pt[..len] {
            return 0xDEAD_0003_0000_0002;
        }

        let odd_len = len - 3;
        modes::ctr_xor(&cipher, &iv, &pt[..odd_len], &mut ct_ctr[..odd_len]);
        modes::ctr_xor(&cipher, &iv, &ct_ctr[..odd_len], &mut dec[..odd_len]);
        if dec[..odd_len] != pt[..odd_len] {
            return 0xDEAD_0003_0000_0003;
        }

        modes::cbc_mac(&cipher, &ct_cbc[..len], &mut tag);
        checksum = fnv1a64(checksum, &ct_cbc[..len]);
        checksum = fnv1a64(checksum, &ct_ctr[..odd_len]);
        checksum = fnv1a64(checksum, &tag);

        round += 1;
    }

    checksum
}
