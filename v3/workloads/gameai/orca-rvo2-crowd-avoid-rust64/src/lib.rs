#![no_std]

extern crate alloc;

mod alloc_bump;
mod kdtree;
mod lp;
mod orca;
mod orca_types;
mod sim;

use core::panic::PanicInfo;

use alloc_bump::reset_heap;
use sim::{
    run_circle_antipodal_scenario, run_corridor_pillars_scenario, run_kats,
    run_plaza_intersection_scenario,
};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut checksum = match run_kats() {
        Some(c) => c,
        None => return 0xDEAD_0001,
    };
    reset_heap();

    checksum = run_circle_antipodal_scenario(checksum);
    reset_heap();

    checksum = run_corridor_pillars_scenario(checksum);
    reset_heap();

    checksum = run_plaza_intersection_scenario(checksum);
    reset_heap();

    checksum
}
