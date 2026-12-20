#![no_std]

extern crate alloc;

mod alloc_bump;
mod avl;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::avl::AvlTree;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let mut tree = AvlTree::with_capacity(4096);
    let mut rng = 0xA71B_CA11_DEAD_BEEFu64;
    let mut acc = 0xcbf2_9ce4_8422_2325u64;

    // Wave 1: ascending & descending inserts triggering LL/RR rotations
    for i in 1..=512u32 {
        tree.insert(i * 4, (i as u64) * 131);
    }
    for i in (1..=512u32).rev() {
        tree.insert(i * 4 + 2, (i as u64) * 257);
    }
    if !tree.verify_invariants() {
        return 0xDEAD_0001;
    }
    acc ^= ((tree.len() as u64) << 16) ^ (tree.height() as u64);

    // Wave 2: Zig-zag alternating high/low inserts stressing LR/RL double rotations
    for i in 0..256u32 {
        let k = if (i & 1) == 0 { 10000 + i * 3 } else { 10000 - i * 3 };
        tree.insert(k, (k as u64) ^ 0x1234_5678);
    }
    if !tree.verify_invariants() {
        return 0xDEAD_0002;
    }

    // Wave 3: Mixed random insert/delete/select_kth/rank/range_count
    for step in 0..2500u32 {
        let r = splitmix64(&mut rng);
        let k = ((r % 3000) as u32) + 1;
        let op = (r >> 32) % 10;

        match op {
            0..=3 => {
                tree.insert(k, r ^ (step as u64));
            }
            4..=5 => {
                tree.delete(k);
            }
            6 => {
                if let Some(v) = tree.find(k) {
                    let rk = tree.rank(k);
                    if let Some((sk, sv)) = tree.select_kth(rk) {
                        if sk != k || sv != v {
                            return 0xDEAD_0003;
                        }
                    } else {
                        return 0xDEAD_0004;
                    }
                    acc = acc.wrapping_mul(1099511628211) ^ v ^ (rk as u64);
                }
            }
            7..=8 => {
                let n = tree.len();
                if n > 0 {
                    let idx = ((r >> 16) as u32) % n;
                    if let Some((sk, sv)) = tree.select_kth(idx) {
                        acc = acc.wrapping_mul(1099511628211) ^ ((sk as u64) << 16) ^ sv;
                    }
                }
            }
            _ => {
                let lo = k;
                let hi = k + ((r >> 40) as u32 & 255);
                let cnt = tree.range_count(lo, hi);
                acc = acc.wrapping_mul(1099511628211) ^ (cnt as u64);
            }
        }

        if (step & 255) == 255 && !tree.verify_invariants() {
            return 0xDEAD_0005;
        }
    }

    if !tree.verify_invariants() {
        return 0xDEAD_0006;
    }

    let mut inorder = Vec::with_capacity(tree.len() as usize + 1);
    tree.digest_inorder(&mut inorder);
    inorder.push(acc);

    let bytes = unsafe {
        core::slice::from_raw_parts(
            inorder.as_ptr() as *const u8,
            inorder.len() * core::mem::size_of::<u64>(),
        )
    };
    xxh3_64(bytes)
}
