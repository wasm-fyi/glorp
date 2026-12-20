#![no_std]

mod corpus;
mod lzo1x;

use core::panic::PanicInfo;
use corpus::{generate_corpus, MAX_INPUT_LEN};
use lzo1x::{lzo1x_1_compress_with_m1, lzo1x_decompress_safe, D_SIZE, LzoStats};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

const MAX_COMP_LEN: usize = MAX_INPUT_LEN + (MAX_INPUT_LEN / 16) + 128;

static mut DICT: [u32; D_SIZE] = [0; D_SIZE];
static mut IN_BUF: [u8; MAX_INPUT_LEN] = [0; MAX_INPUT_LEN];
static mut COMP_BUF: [u8; MAX_COMP_LEN] = [0; MAX_COMP_LEN];
static mut DEC_BUF: [u8; MAX_INPUT_LEN] = [0; MAX_INPUT_LEN];

#[inline(always)]
fn fnv1a_bytes(mut h: u64, data: &[u8]) -> u64 {
    let mut i = 0;
    while i < data.len() {
        h ^= data[i] as u64;
        h = h.wrapping_mul(1099511628211);
        i += 1;
    }
    h
}

#[inline(always)]
fn fnv1a_u32(mut h: u64, v: u32) -> u64 {
    h ^= v as u64;
    h = h.wrapping_mul(1099511628211);
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // Safety: single-threaded core Wasm execution, all buffers reset/overwritten per invocation.
    let dict = unsafe { &mut *(&raw mut DICT) };
    let in_buf = unsafe { &mut *(&raw mut IN_BUF) };
    let comp_buf = unsafe { &mut *(&raw mut COMP_BUF) };
    let dec_buf = unsafe { &mut *(&raw mut DEC_BUF) };

    let mut stats = LzoStats::new();
    let mut hash = 14695981039346656037u64;

    let mut profile = 0u32;
    while profile < 3 {
        let in_len = generate_corpus(profile, in_buf);

        let comp_len = match lzo1x_1_compress_with_m1(&in_buf[..in_len], comp_buf, dict, &mut stats) {
            Some(n) => n,
            None => return 0xDEAD000100000000 | (profile as u64),
        };

        let mut i = 0;
        while i < in_len {
            dec_buf[i] = 0xAA;
            i += 1;
        }

        let dec_len = match lzo1x_decompress_safe(&comp_buf[..comp_len], &mut dec_buf[..in_len]) {
            Some(n) => n,
            None => return 0xDEAD000200000000 | (profile as u64),
        };

        if dec_len != in_len {
            return 0xDEAD000300000000 | (dec_len as u64);
        }

        let mut idx = 0;
        while idx < in_len {
            if dec_buf[idx] != in_buf[idx] {
                return 0xDEAD000400000000 | (idx as u64);
            }
            idx += 1;
        }

        hash = fnv1a_u32(hash, comp_len as u32);
        hash = fnv1a_bytes(hash, &comp_buf[..comp_len]);
        hash = fnv1a_bytes(hash, &dec_buf[..dec_len]);

        profile += 1;
    }

    // Ensure M1, M2, M3, M4 opcodes and literal runs were all exercised
    if stats.m1_count == 0
        || stats.m2_count == 0
        || stats.m3_count == 0
        || stats.m4_count == 0
        || stats.lit_runs == 0
    {
        return 0xDEAD000500000000
            | ((stats.m1_count as u64) & 0xFF)
            | (((stats.m2_count as u64) & 0xFF) << 8)
            | (((stats.m3_count as u64) & 0xFF) << 16)
            | (((stats.m4_count as u64) & 0xFF) << 24);
    }

    hash = fnv1a_u32(hash, stats.m1_count);
    hash = fnv1a_u32(hash, stats.m2_count);
    hash = fnv1a_u32(hash, stats.m3_count);
    hash = fnv1a_u32(hash, stats.m4_count);
    hash = fnv1a_u32(hash, stats.lit_runs);
    hash
}
