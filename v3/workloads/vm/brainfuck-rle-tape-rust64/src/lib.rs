#![no_std]

extern crate alloc;

mod alloc_bump;
mod compiler;
mod programs;
mod vm;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use compiler::compile_rle;
use programs::{BF_HELLO, BF_PRIME_CHECK, BF_ROT13, BF_SIERPINSKI, BF_SQUARES, BF_WRAP_TEST};
use vm::{run_naive, BfVm};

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

fn is_prime_ref(n: u8) -> bool {
    if n < 2 {
        return false;
    }
    let mut d = 2u8;
    while (d as u16) * (d as u16) <= (n as u16) {
        if n % d == 0 {
            return false;
        }
        d += 1;
    }
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();
    let mut vm = BfVm::new();
    let mut acc: u64 = 14695981039346656037;

    // 1. Hello World + differential check against naive interpreter
    let c_hello = match compile_rle(BF_HELLO) {
        Ok(c) => c,
        Err(_) => return 0xDEAD_0001,
    };
    let r_hello = match vm.run_compiled(&c_hello, b"", 500_000) {
        Ok(r) => r,
        Err(_) => return 0xDEAD_0002,
    };
    if r_hello.output.as_slice() != b"Hello World!\n" {
        return 0xDEAD_0003;
    }
    let n_hello = match run_naive(BF_HELLO, b"", 500_000) {
        Ok(o) => o,
        Err(_) => return 0xDEAD_0004,
    };
    if n_hello != r_hello.output {
        return 0xDEAD_0005;
    }
    acc = mix64(acc, xxh3_64(&r_hello.output));
    acc = mix64(acc, r_hello.instructions_executed);

    // 2. Squares 0^2..100^2 + differential check
    let c_sq = match compile_rle(BF_SQUARES) {
        Ok(c) => c,
        Err(_) => return 0xDEAD_0006,
    };
    let r_sq = match vm.run_compiled(&c_sq, b"", 2_000_000) {
        Ok(r) => r,
        Err(_) => return 0xDEAD_0007,
    };
    let n_sq = match run_naive(BF_SQUARES, b"", 5_000_000) {
        Ok(o) => o,
        Err(_) => return 0xDEAD_0008,
    };
    if n_sq != r_sq.output || r_sq.output.len() < 200 {
        return 0xDEAD_0009;
    }
    acc = mix64(acc, xxh3_64(&r_sq.output));
    acc = mix64(acc, c_sq.len() as u64);
    acc = mix64(acc, r_sq.instructions_executed);

    // 3. Sierpinski triangle generator
    let c_sierp = match compile_rle(BF_SIERPINSKI) {
        Ok(c) => c,
        Err(_) => return 0xDEAD_000A,
    };
    let r_sierp = match vm.run_compiled(&c_sierp, b"", 2_000_000) {
        Ok(r) => r,
        Err(_) => return 0xDEAD_000B,
    };
    if r_sierp.output.len() < 100 {
        return 0xDEAD_000C;
    }
    acc = mix64(acc, xxh3_64(&r_sierp.output));
    acc = mix64(acc, r_sierp.instructions_executed);

    // 4. 30KB tape pointer wrap + u8 arithmetic wrap test
    let c_wrap = match compile_rle(BF_WRAP_TEST) {
        Ok(c) => c,
        Err(_) => return 0xDEAD_000D,
    };
    let r_wrap = match vm.run_compiled(&c_wrap, b"", 100_000) {
        Ok(r) => r,
        Err(_) => return 0xDEAD_000E,
    };
    let n_wrap = match run_naive(BF_WRAP_TEST, b"", 100_000) {
        Ok(o) => o,
        Err(_) => return 0xDEAD_000F,
    };
    if n_wrap != r_wrap.output || r_wrap.output.is_empty() {
        return 0xDEAD_0010;
    }
    acc = mix64(acc, xxh3_64(&r_wrap.output));

    // 5. ROT13 stream cipher with ',' input (0xFF EOT sentinel)
    let c_rot = match compile_rle(BF_ROT13) {
        Ok(c) => c,
        Err(_) => return 0xDEAD_0011,
    };
    let msg = b"The Quick Brown Fox Jumps Over 13 Lazy Dogs! WebAssembly MVP.";
    let mut in1 = Vec::with_capacity(msg.len() + 1);
    in1.extend_from_slice(msg);
    in1.push(0xFF);
    let r_rot1 = match vm.run_compiled(&c_rot, &in1, 1_000_000) {
        Ok(r) => r,
        Err(_) => return 0xDEAD_0012,
    };
    let mut in2 = Vec::with_capacity(r_rot1.output.len() + 1);
    in2.extend_from_slice(&r_rot1.output);
    in2.push(0xFF);
    let r_rot2 = match vm.run_compiled(&c_rot, &in2, 1_000_000) {
        Ok(r) => r,
        Err(_) => return 0xDEAD_0013,
    };
    if r_rot2.output.as_slice() != msg {
        return 0xDEAD_0014;
    }
    acc = mix64(acc, xxh3_64(&r_rot1.output));
    acc = mix64(acc, r_rot1.instructions_executed);

    // 6. Trial-division primality tests for n = 2..=80
    let c_prime = match compile_rle(BF_PRIME_CHECK) {
        Ok(c) => c,
        Err(_) => return 0xDEAD_0015,
    };
    let mut prime_count = 0u64;
    for n in 2u8..=80 {
        let res = match vm.run_compiled(&c_prime, &[n], 5_000_000) {
            Ok(r) => r,
            Err(_) => return 0xDEAD_0016,
        };
        if res.output.len() != 1 {
            return 0xDEAD_0017;
        }
        let bf_is_prime = res.output[0] != 0;
        if bf_is_prime != is_prime_ref(n) {
            return 0xDEAD_0018 ^ (n as u64);
        }
        if bf_is_prime {
            prime_count += 1;
        }
        acc = mix64(acc, res.instructions_executed ^ (n as u64));
        acc = mix64(acc, res.final_ptr as u64);
        acc = mix64(acc, res.tape_nonzero as u64);
    }
    if prime_count != 22 {
        return 0xDEAD_0019;
    }

    // Hash compiled RLE opcodes across all programs
    for prog in [&c_hello, &c_sq, &c_sierp, &c_wrap, &c_rot, &c_prime] {
        for ins in prog {
            acc = mix64(acc, ((ins.tag_byte() as u64) << 32) | (ins.arg as u32 as u64));
        }
    }

    acc
}
