#![no_std]

extern crate alloc;

mod alloc_bump;
mod cht;
mod instances;
mod wqs;

use core::panic::PanicInfo;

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
    alloc_bump::reset_heap();
    instances::run_wqs_suite()
}
