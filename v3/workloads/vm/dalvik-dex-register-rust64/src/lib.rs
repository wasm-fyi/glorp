#![no_std]

extern crate alloc;

mod alloc_bump;
mod dex_builder;
mod dex_format;
mod suites;
mod vm;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use dex_format::parse_dex;
use suites::build_workload_dex;
use vm::DalvikVm;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline(always)]
fn mix64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h = h.wrapping_mul(1099511628211);
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let (dex_bytes, ids) = build_workload_dex();
    let dex = match parse_dex(&dex_bytes) {
        Ok(d) => d,
        Err(_) => return 0xDEAD_0001,
    };

    let mut vm = DalvikVm::new(&dex);
    let mut acc: u64 = xxh3_64(&dex_bytes);
    acc = mix64(acc, dex.checksum as u64);

    // 1. OOP invoke-virtual / invoke-super / instanceof
    let r1 = match vm.run_method(&dex, ids.test_oop_method, &[], 500_000) {
        Ok(v) => v as u32,
        Err(_) => return 0xDEAD_0002,
    };
    if r1 != 5120 {
        return 0xDEAD_0003 ^ (r1 as u64);
    }
    acc = mix64(acc, r1 as u64);

    // 2. filled-new-array + fill-array-data + packed-switch + sparse-switch
    let r2 = match vm.run_method(&dex, ids.test_switch_array_method, &[], 500_000) {
        Ok(v) => v as u32,
        Err(_) => return 0xDEAD_0004,
    };
    // Expected: v5=[1,2,3,4,5], v6=[10,7,42,9,1000,3]
    // i=0: v4=1, v2=10 (sparse 100) -> +101
    // i=1: v4=2, v2=7 (packed 1 -> 22) -> +24
    // i=2: v4=3, v2=42 (sparse 200) -> +203
    // i=3: v4=4, v2=9 (packed default -> 1) -> +5
    // i=4: v4=5, v2=1000 (sparse 300) -> +305
    // i=5: v4=1, v2=3 (packed default -> 1) -> +2
    // Total = 101 + 24 + 203 + 5 + 305 + 2 = 640!
    if r2 != 640 {
        return 0xDEAD_0005 ^ (r2 as u64);
    }
    acc = mix64(acc, r2 as u64);

    // 3. 64-bit wide-register arithmetic + cmp-long
    let r3 = match vm.run_method(&dex, ids.test_wide_long_method, &[], 500_000) {
        Ok(v) => v,
        Err(_) => return 0xDEAD_0006,
    };
    acc = mix64(acc, r3);

    // 4. Multi-frame try/catch unwinding (333 + 1111 + 2222 = 3666)
    let r4 = match vm.run_method(&dex, ids.test_exceptions_method, &[], 500_000) {
        Ok(v) => v as u32,
        Err(_) => return 0xDEAD_0007,
    };
    if r4 != 3666 || vm.throw_count != 2 || vm.catch_count != 2 {
        return 0xDEAD_0008 ^ (r4 as u64);
    }
    acc = mix64(acc, r4 as u64);
    acc = mix64(acc, vm.insn_count);
    acc = mix64(acc, vm.invoke_count);
    acc = mix64(acc, vm.heap.len() as u64);

    acc
}
