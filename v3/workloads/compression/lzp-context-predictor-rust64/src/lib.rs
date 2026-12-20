#![no_std]

mod corpus;
mod hash;
mod lzp;

use core::panic::PanicInfo;
use lzp::LzpTable;

const BLOCK_CAPACITY: usize = 12288;
const COMP_CAPACITY: usize = BLOCK_CAPACITY + (BLOCK_CAPACITY / 8) + 64;
const NUM_BLOCKS: u32 = 6;

static mut TABLE: LzpTable = LzpTable::new();
static mut INPUT_BUF: [u8; BLOCK_CAPACITY] = [0u8; BLOCK_CAPACITY];
static mut COMP_BUF: [u8; COMP_CAPACITY] = [0u8; COMP_CAPACITY];
static mut DECOMP_BUF: [u8; BLOCK_CAPACITY] = [0u8; BLOCK_CAPACITY];

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // SAFETY: Single-threaded Wasm core execution with deterministic full reset.
    let (table, input, comp, decomp) = unsafe {
        (
            &mut *core::ptr::addr_of_mut!(TABLE),
            &mut *core::ptr::addr_of_mut!(INPUT_BUF),
            &mut *core::ptr::addr_of_mut!(COMP_BUF),
            &mut *core::ptr::addr_of_mut!(DECOMP_BUF),
        )
    };

    let mut comp_crc: u32 = 0;
    let mut decomp_crc: u32 = 0;
    let mut comp_fnv: u64 = 14695981039346656037;
    let mut decomp_fnv: u64 = 14695981039346656037;
    let mut total_in: u64 = 0;
    let mut total_comp: u64 = 0;

    let mut b: u32 = 0;
    while b < NUM_BLOCKS {
        let cap = 8192 + ((b as usize) * 640);
        let in_len = corpus::generate_structured_text(input, cap, b);
        if in_len > BLOCK_CAPACITY {
            return 0xDEAD_0000_0000_0000 | (b as u64);
        }

        // SAFETY: in_len <= BLOCK_CAPACITY
        let in_slice = unsafe { core::slice::from_raw_parts(input.as_ptr(), in_len) };
        let comp_len = match lzp::compress(table, in_slice, comp) {
            Some(len) => len,
            None => return 0xDEAD_0001_0000_0000 | (b as u64),
        };
        if comp_len > COMP_CAPACITY {
            return 0xDEAD_0005_0000_0000 | (b as u64);
        }

        let mut i = 0;
        while i < in_len {
            // SAFETY: i < in_len <= BLOCK_CAPACITY
            unsafe {
                *decomp.get_unchecked_mut(i) = 0x5A;
            }
            i += 1;
        }

        // SAFETY: comp_len <= COMP_CAPACITY
        let comp_slice = unsafe { core::slice::from_raw_parts(comp.as_ptr(), comp_len) };
        let decomp_len = match lzp::decompress(table, comp_slice, decomp) {
            Some(len) => len,
            None => return 0xDEAD_0002_0000_0000 | (b as u64),
        };

        if decomp_len != in_len {
            return 0xDEAD_0003_0000_0000 | (decomp_len as u64);
        }

        let mut j = 0;
        while j < in_len {
            // SAFETY: j < in_len <= BLOCK_CAPACITY
            let mismatch = unsafe { *decomp.get_unchecked(j) != *input.get_unchecked(j) };
            if mismatch {
                return 0xDEAD_0004_0000_0000 | ((b as u64) << 16) | (j as u64);
            }
            j += 1;
        }

        // SAFETY: comp_len <= COMP_CAPACITY, in_len <= BLOCK_CAPACITY
        let decomp_slice = unsafe { core::slice::from_raw_parts(decomp.as_ptr(), in_len) };
        comp_crc = hash::crc32_update(comp_crc, comp_slice);
        decomp_crc = hash::crc32_update(decomp_crc, decomp_slice);
        comp_fnv = hash::fnv1a_update(comp_fnv, comp_slice);
        decomp_fnv = hash::fnv1a_update(decomp_fnv, decomp_slice);
        total_in += in_len as u64;
        total_comp += comp_len as u64;

        b += 1;
    }

    let mut digest = comp_fnv ^ decomp_fnv.rotate_left(13);
    digest ^= ((comp_crc as u64) << 32) | (decomp_crc as u64);
    digest ^= (total_comp << 20) ^ total_in;
    digest
}
