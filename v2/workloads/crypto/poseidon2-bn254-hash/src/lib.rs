#![no_std]

extern crate alloc;

mod bn254_fr;
mod poseidon2;

use alloc::vec::Vec;
use core::alloc::{GlobalAlloc, Layout};
use core::arch::wasm32::*;
use core::cell::UnsafeCell;
use core::panic::PanicInfo;

use bn254_fr::Fr;
use poseidon2::Poseidon2Params;

const HEAP_BYTES: usize = 256 * 1024;

#[repr(align(16))]
struct BumpHeap {
    buf: UnsafeCell<[u8; HEAP_BYTES]>,
    off: UnsafeCell<usize>,
}

unsafe impl Sync for BumpHeap {}

impl BumpHeap {
    const fn new() -> Self {
        Self {
            buf: UnsafeCell::new([0u8; HEAP_BYTES]),
            off: UnsafeCell::new(0),
        }
    }

    unsafe fn reset(&self) {
        *self.off.get() = 0;
    }
}

#[global_allocator]
static ALLOC: BumpHeap = BumpHeap::new();

unsafe impl GlobalAlloc for BumpHeap {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(16);
        let cur = *self.off.get();
        let start = (cur + align - 1) & !(align - 1);
        let end = start + layout.size();
        if end > HEAP_BYTES {
            core::arch::wasm32::unreachable();
        }
        *self.off.get() = end;
        (*self.buf.get()).as_mut_ptr().add(start)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}
}

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn mix64(mut x: u64) -> u64 {
    x = x.wrapping_add(0x9e3779b97f4a7c15);
    x = (x ^ (x >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    x = (x ^ (x >> 27)).wrapping_mul(0x94d049bb133111eb);
    x ^ (x >> 31)
}

/// Saturating float-to-int witness quantization into BN254 Fr elements.
#[inline(never)]
fn quantize_witness_batch(seed: u64, out: &mut [Fr; 4]) {
    let base = (seed & 0xFFFF) as f32;
    let fvec = f32x4(
        base * 1.125 + 17.5,
        base * 2.375 - 42.25,
        base * 3.625 + 109.75,
        base * 4.875 + 511.125,
    );
    let q = i32x4_trunc_sat_f32x4(fvec);
    out[0] = Fr::from_u64(i32x4_extract_lane::<0>(q) as u32 as u64);
    out[1] = Fr::from_u64(i32x4_extract_lane::<1>(q) as u32 as u64);
    out[2] = Fr::from_u64(i32x4_extract_lane::<2>(q) as u32 as u64);
    out[3] = Fr::from_u64(i32x4_extract_lane::<3>(q) as u32 as u64);
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { ALLOC.reset() };

    // 1. Verify BN254 Montgomery field identities: 1*R == 1, a * 1 == a, (a+b)-b == a, (a+b)^2 == a^2 + 2ab + b^2
    let a = Fr::from_u64(0x1234_5678_9abc_def0);
    let b = Fr::from_u64(0xfedc_ba98_7654_3210);
    if !a.mul(bn254_fr::R_ONE).simd_eq(a) || !a.add(b).sub(b).simd_eq(a) {
        return 0xdead0001;
    }
    let lhs = a.add(b).sq();
    let rhs = a.sq().add(a.mul(b).double()).add(b.sq());
    if !lhs.simd_eq(rhs) {
        return 0xdead0002;
    }

    let params = Poseidon2Params::new();
    let domain_node = Fr::from_u64(0x5a4b_4d52_4b4c);

    // 2. Build a 64-leaf Poseidon2 Merkle tree (depth 6) over quantized ZK witness preimages.
    const LEAVES: usize = 64;
    let mut tree: Vec<Vec<Fr>> = Vec::with_capacity(7);
    let mut leaves = Vec::with_capacity(LEAVES);

    let mut rng: u64 = 0x504f534549444f4e;
    for i in 0..LEAVES {
        rng = mix64(rng ^ (i as u64));
        let mut witness = [Fr::ZERO; 4];
        quantize_witness_batch(rng, &mut witness);
        leaves.push(params.sponge_hash(&witness));
    }
    tree.push(leaves);

    while tree.last().unwrap().len() > 1 {
        let prev = tree.last().unwrap();
        let mut next = Vec::with_capacity(prev.len() / 2);
        for pair in prev.chunks_exact(2) {
            next.push(params.compress2(pair[0], pair[1], domain_node));
        }
        tree.push(next);
    }

    let root = tree.last().unwrap()[0];
    let mut checksum = root.simd_fold();

    // 3. Generate and verify Merkle inclusion proofs for all 64 leaves!
    for leaf_idx in 0..LEAVES {
        let mut cur = tree[0][leaf_idx];
        let mut idx = leaf_idx;
        for level in 0..6 {
            let sibling = tree[level][idx ^ 1];
            if (idx & 1) == 0 {
                cur = params.compress2(cur, sibling, domain_node);
            } else {
                cur = params.compress2(sibling, cur, domain_node);
            }
            idx >>= 1;
        }
        if !cur.simd_eq(root) {
            return 0xdead0010 + (leaf_idx as u64);
        }
        checksum = mix64(checksum ^ cur.simd_fold());
    }

    // 4. Chain 32 sponge hashes of varying lengths (1..8 elements)
    let mut acc = root;
    for round in 0..32usize {
        let mut msg = [Fr::ZERO; 8];
        let len = (round % 8) + 1;
        for j in 0..len {
            acc = acc.add(Fr::from_u64((round * 13 + j) as u64));
            msg[j] = acc;
        }
        acc = params.sponge_hash(&msg[..len]);
        checksum = mix64(checksum ^ acc.simd_fold());
    }

    checksum
}
