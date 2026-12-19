#![no_std]

use core::panic::PanicInfo;
use core::ptr::addr_of_mut;
use highway::{HighwayHash, HighwayHasher, Key, PortableHash, WasmHash};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

const BUF_LEN: usize = 8192;
static mut DATA_BUF: [u8; BUF_LEN] = [0; BUF_LEN];

#[inline]
fn fnv1a_u64(mut h: u64, v: u64) -> u64 {
    let mut s = 0;
    while s < 64 {
        h ^= (v >> s) & 0xff;
        h = h.wrapping_mul(1099511628211);
        s += 8;
    }
    h
}

fn verify_kat() -> bool {
    let key = Key([1, 2, 3, 4]);

    // Official Google HighwayHash 64/128/256-bit KAT on [255]
    if WasmHash::new(key).hash64(&[255]) != 0x7858_f24d_2d79_b2b2 {
        return false;
    }
    if WasmHash::new(key).hash128(&[255]) != [0xbb00_7d24_62e7_7f3c, 0x2245_08f9_16b3_991f] {
        return false;
    }
    if WasmHash::new(key).hash256(&[255])
        != [
            0x7161_cadb_f7cd_70e1,
            0xaac4_905d_e62b_2f5e,
            0x07b0_2b93_6933_faa7,
            0xc8ef_cfc4_5b23_9f8d,
        ]
    {
        return false;
    }

    // Cross-verify WasmHash (simd128) against PortableHash across 0..71 byte lengths
    let mut sample = [0u8; 71];
    for (i, b) in sample.iter_mut().enumerate() {
        *b = (i as u8).wrapping_mul(29).wrapping_add(7);
    }
    for &len in &[0usize, 1, 7, 16, 31, 32, 33, 64, 71] {
        let w = WasmHash::new(key).hash256(&sample[..len]);
        let p = PortableHash::new(key).hash256(&sample[..len]);
        if w != p {
            return false;
        }
    }

    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_kat() {
        return 0xDEAD0001;
    }

    let mut acc: u64 = 14695981039346656037;
    let mut rng: u64 = 0x9e3779b97f4a7c15;

    let buf = unsafe { &mut *addr_of_mut!(DATA_BUF) };
    for chunk in buf.chunks_exact_mut(8) {
        rng ^= rng << 13;
        rng ^= rng >> 7;
        rng ^= rng << 17;
        chunk.copy_from_slice(&rng.to_le_bytes());
    }

    // Evaluate 64-bit, 128-bit, and 256-bit HighwayHash MACs across varying chunk slices & keys
    for round in 0..24usize {
        let mut k = [0u64; 4];
        for lane in &mut k {
            rng ^= rng << 13;
            rng ^= rng >> 7;
            rng ^= rng << 17;
            *lane = rng;
        }
        let key = Key(k);
        let len = 32 + round * 337;
        let slice = &buf[..len];

        // Streaming 256-bit MAC via HighwayHasher (selects WasmHash simd128)
        let mut h256 = HighwayHasher::new(key);
        let split = len / 3;
        h256.append(&slice[..split]);
        h256.append(&slice[split..]);
        let mac256 = h256.finalize256();
        for &w in &mac256 {
            acc = fnv1a_u64(acc, w);
        }

        // 128-bit MAC on shifted offset
        let mac128 = WasmHash::new(key).hash128(&buf[round * 11..round * 11 + len / 2]);
        acc = fnv1a_u64(acc, mac128[0]);
        acc = fnv1a_u64(acc, mac128[1]);

        // 64-bit MAC on short tail
        let mac64 = WasmHash::new(key).hash64(&buf[len - 19..len]);
        acc = fnv1a_u64(acc, mac64);
    }

    acc
}
