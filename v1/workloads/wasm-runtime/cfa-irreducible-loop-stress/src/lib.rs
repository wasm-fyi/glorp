#![no_std]

extern crate alloc;

mod alloc_bump;
mod cfg_analysis;
mod relooper;

use alloc::vec::Vec;
use alloc_bump::reset_heap;
use cfg_analysis::count_irreducible_edges;
use core::panic::PanicInfo;
use relooper::{run_relooper_cfg, CfgVmState};
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let (non_dom_cross, reachable) = count_irreducible_edges();
    if non_dom_cross < 10 || reachable != 16 {
        return 0xDEAD_0001;
    }

    let mut master = Xxh64::new(0x9E37_79B9_7F4A_7C15);
    master.update(&non_dom_cross.to_le_bytes());
    master.update(&reachable.to_le_bytes());

    // Execute 16 deterministic program schedules through the 16-block Relooper CFG
    let mut run_idx: u64 = 0;
    while run_idx < 16 {
        let mut prog = Vec::with_capacity(64);
        let mut s = 0xD1B5_4A32_D192_ED03u64 ^ run_idx.wrapping_mul(0x9E37_79B9_7F4A_7C15);
        let mut k = 0;
        while k < 64 {
            s = s.wrapping_mul(6364136223846793005).wrapping_add(1);
            prog.push(((s >> 32) ^ (k as u64)) as u8);
            k += 1;
        }

        let mut vm = CfgVmState::new(0xCAFE_BABE_0000_0000 | run_idx, 1280);
        let digest = run_relooper_cfg(&mut vm, &prog);
        master.update(&digest.to_le_bytes());
        master.update(&vm.steps.to_le_bytes());
        master.update(&vm.trace_crc.to_le_bytes());
        run_idx += 1;
    }

    master.digest()
}
