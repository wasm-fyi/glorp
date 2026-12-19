#![no_std]

extern crate alloc;

mod alloc_bump;
mod compiler;
mod db;
mod lexer_simd;
mod workload;

use core::panic::PanicInfo;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();
    workload::run_salsa_workload()
}
