#![no_std]

extern crate alloc;

mod alloc_bump;
mod ast;
mod nfa;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::ast::compile_to_postfix;
use crate::nfa::{NfaSim, ThompsonNfa};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn compile(pat: &[u8]) -> Option<ThompsonNfa> {
    let post = compile_to_postfix(pat)?;
    ThompsonNfa::compile(post)
}

fn verify_golden_tests(sim: &mut NfaSim) -> Option<u64> {
    // 1. Pathological ReDoS patterns: must finish in O(mn) without exponential backtracking
    let redos1 = compile(b"^(a+)+b$")?;
    let mut bad1 = Vec::with_capacity(64);
    bad1.resize(40, b'a');
    if redos1.is_match_full(sim, &bad1) {
        return None;
    }
    bad1.push(b'b');
    if !redos1.is_match_full(sim, &bad1) {
        return None;
    }

    // Classic Cox pathological pattern: a?^n a^n against a^n
    let redos2 = compile(b"^a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a{20}$")?;
    let mut a20 = Vec::with_capacity(24);
    a20.resize(20, b'a');
    if !redos2.is_match_full(sim, &a20) {
        return None;
    }
    a20.resize(19, b'a');
    if redos2.is_match_full(sim, &a20) {
        return None;
    }

    // 2. ISO-8601 timestamp with bounded repetition & alternation
    let ts_re = compile(b"^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(?:Z|[+-]\\d{2}:\\d{2})$")?;
    if !ts_re.is_match_full(sim, b"2026-12-18T15:19:00Z") {
        return None;
    }
    if !ts_re.is_match_full(sim, b"2026-12-18T15:19:00-08:00") {
        return None;
    }
    if ts_re.is_match_full(sim, b"2026-12-18 15:19:00Z") {
        return None;
    }

    // 3. Quoted string with escape handling & negated character class
    let str_re = compile(b"\"(?:[^\"\\\\]|\\\\.)*\"")?;
    if !str_re.find_any(sim, b"key = \"hello \\\"world\\\"\\\\n\"") {
        return None;
    }
    if str_re.is_match_full(sim, b"\"unclosed") {
        return None;
    }

    // 4. SemVer-like and IPv4-like patterns
    let ipv4_re = compile(b"^(?:\\d{1,3}\\.){3}\\d{1,3}$")?;
    if !ipv4_re.is_match_full(sim, b"192.168.10.42") {
        return None;
    }
    if ipv4_re.is_match_full(sim, b"192.168.10") {
        return None;
    }

    Some(0x55aa33cc99117722u64)
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn push_u32(out: &mut Vec<u8>, mut v: u32) {
    if v == 0 {
        out.push(b'0');
        return;
    }
    let mut tmp = [0u8; 12];
    let mut n = 0;
    while v > 0 {
        tmp[n] = b'0' + (v % 10) as u8;
        v /= 10;
        n += 1;
    }
    while n > 0 {
        n -= 1;
        out.push(tmp[n]);
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let mut sim = NfaSim::new(256);
    let mut acc: [u8; 16] = [0; 16];
    let golden = match verify_golden_tests(&mut sim) {
        Some(v) => v,
        None => return 0xDEAD0001,
    };
    acc[..8].copy_from_slice(&golden.to_le_bytes());

    let patterns: [&[u8]; 8] = [
        b"^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(?:Z|[+-]\\d{2}:\\d{2}) \\[(?:INFO|WARN|ERROR)\\] [a-z_][a-z0-9_]*: .*$",
        b"(?:25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.(?:25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.(?:25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.(?:25[0-5]|2[0-4]\\d|[01]?\\d\\d?)",
        b"\"(?:[^\"\\\\]|\\\\.)*\"",
        b"^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$",
        b"(?:GET|POST|PUT|DELETE) /(?:api|v1|v2)/[a-z0-9_/-]+\\??[a-z0-9_=&]*",
        b"0x[0-9a-fA-F]{4,8}|-?\\d+(?:\\.\\d+)?",
        b"(?:a|aa)+b",
        b"[a-zA-Z_][a-zA-Z0-9_]*\\((?:[a-zA-Z0-9_]+(?:,\\s*[a-zA-Z0-9_]+)*)?\\)",
    ];

    let mut nfas: Vec<ThompsonNfa> = Vec::with_capacity(patterns.len());
    for p in &patterns {
        match compile(p) {
            Some(nfa) => nfas.push(nfa),
            None => return 0xDEAD0002,
        }
    }

    let mut rng = 0x9876_5432_10fe_dcba_u64;
    let mut line: Vec<u8> = Vec::with_capacity(256);
    let mut match_summary: Vec<u8> = Vec::with_capacity(1024);

    let levels: [&[u8]; 4] = [b"INFO", b"WARN", b"ERROR", b"DEBUG"];
    let methods: [&[u8]; 4] = [b"GET", b"POST", b"PUT", b"DELETE"];

    for step in 0..96u32 {
        line.clear();
        let r = splitmix64(&mut rng);
        match step % 4 {
            0 => {
                // Structured timestamped log line
                line.extend_from_slice(b"2026-12-18T15:");
                let mm = ((r % 60) as u32) + 10;
                push_u32(&mut line, if mm >= 60 { mm - 50 } else { mm });
                line.push(b':');
                let ss = (((r >> 8) % 50) as u32) + 10;
                push_u32(&mut line, ss);
                line.extend_from_slice(if (r & 1) == 0 { b"Z [" } else { b"+02:00 [" });
                line.extend_from_slice(levels[((r >> 16) % 4) as usize]);
                line.extend_from_slice(b"] svc_worker: ip=");
                push_u32(&mut line, ((r >> 20) % 256) as u32);
                line.push(b'.');
                push_u32(&mut line, ((r >> 28) % 256) as u32);
                line.push(b'.');
                push_u32(&mut line, ((r >> 36) % 256) as u32);
                line.push(b'.');
                push_u32(&mut line, ((r >> 44) % 256) as u32);
            }
            1 => {
                line.extend_from_slice(methods[(r % 4) as usize]);
                line.extend_from_slice(b" /api/items/");
                push_u32(&mut line, ((r >> 8) % 999) as u32);
                line.extend_from_slice(b"?page=");
                push_u32(&mut line, ((r >> 20) % 20) as u32);
                line.extend_from_slice(b" msg=\"ok\\\"done\"");
            }
            2 => {
                line.extend_from_slice(b"call_fn(arg0, arg1, 0x");
                let hex = b"0123456789abcdef";
                for sh in (0..6).rev() {
                    line.push(hex[((r >> (sh * 4)) & 15) as usize]);
                }
                line.push(b')');
            }
            _ => {
                let n_a = 8 + ((r % 20) as usize);
                for _ in 0..n_a {
                    line.push(b'a');
                }
                if (r & 1) == 0 {
                    line.push(b'b');
                } else {
                    line.push(b'c');
                }
            }
        }

        let mut mask: u8 = 0;
        for (pi, nfa) in nfas.iter().enumerate() {
            if nfa.is_match_full(&mut sim, &line) {
                mask |= 1u8 << pi;
            }
            if nfa.find_any(&mut sim, &line) {
                mask ^= 0x10u8.wrapping_add(pi as u8);
            }
        }
        match_summary.push(mask);
    }

    let h = xxh3_64(&match_summary);
    acc[8..16].copy_from_slice(&h.to_le_bytes());
    xxh3_64(&acc)
}
