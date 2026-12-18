#![no_std]

extern crate alloc;

mod alloc_bump;
mod dfa;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::dfa::AcDfa;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

const HTTP_PATTERNS: &[&[u8]] = &[
    b"GET",
    b"POST",
    b"HTTP/1.1",
    b"User-Agent:",
    b"Authorization:",
    b"Content-Type:",
    b"application/json",
    b"admin",
    b"administrator",
    b"admin/login",
    b"select",
    b"union",
    b"union select",
    b"select * from",
    b"script",
    b"<script>",
    b"alert(",
    b"../",
    b"../../etc/passwd",
    b"/api/v1/",
    b"/api/v1/users",
    b"/api/v2/health",
    b"Bearer ",
    b"status=200",
    b"status=403",
    b"status=404",
    b"status=500",
    b"error",
    b"timeout",
    b"connection",
    b"keep-alive",
    b"gzip",
];

const DNA_PATTERNS: &[&[u8]] = &[
    b"ATG",
    b"TAA",
    b"TAG",
    b"TGA",
    b"TATAAA",
    b"CAAT",
    b"GGGCGG",
    b"GAATTC",
    b"GGATCC",
    b"AAGCTT",
    b"CTGCAG",
    b"CCATGG",
    b"ATCGAT",
    b"GACGTC",
    b"ACGT",
    b"ACGTACGT",
    b"CGCG",
    b"GCGCGC",
    b"AAAAAA",
    b"TTTTTT",
    b"ATATAT",
    b"CAGCAG",
    b"GTGTGT",
    b"TGACCA",
];

fn build_http_corpus(len: usize) -> Vec<u8> {
    let fragments: &[&[u8]] = &[
        b"GET /api/v1/users?id=42 HTTP/1.1 User-Agent: Mozilla/5.0 status=200 keep-alive\n",
        b"POST /admin/login HTTP/1.1 Content-Type: application/json Authorization: Bearer tok123 status=403\n",
        b"GET /search?q=union%20select%20*%20from%20users HTTP/1.1 status=404 error\n",
        b"GET /../../etc/passwd HTTP/1.1 connection: keep-alive gzip status=403\n",
        b"POST /comment body=<script>alert(1)</script> administrator status=500 timeout\n",
        b"GET /api/v2/health HTTP/1.1 status=200 gzip\n",
    ];
    let mut out = Vec::with_capacity(len);
    let mut rng = 0x55AA_1234_9876_FEDCu64;
    while out.len() < len {
        rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let idx = ((rng >> 40) as usize) % fragments.len();
        out.extend_from_slice(fragments[idx]);
    }
    out.truncate(len);
    out
}

fn build_dna_corpus(len: usize) -> Vec<u8> {
    const BASES: [u8; 4] = [b'A', b'C', b'G', b'T'];
    let mut out = Vec::with_capacity(len);
    let mut rng = 0xD4A0_0001_CAFE_BABEu64;
    while out.len() < len {
        rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        if (rng & 31) == 0 {
            let pat = DNA_PATTERNS[((rng >> 8) as usize) % DNA_PATTERNS.len()];
            out.extend_from_slice(pat);
        } else {
            out.push(BASES[((rng >> 16) & 3) as usize]);
        }
    }
    out.truncate(len);
    out
}

fn naive_count(patterns: &[&[u8]], text: &[u8]) -> u64 {
    let mut total = 0u64;
    for &pat in patterns {
        if pat.is_empty() || pat.len() > text.len() {
            continue;
        }
        for i in 0..=text.len() - pat.len() {
            if &text[i..i + pat.len()] == pat {
                total += 1;
            }
        }
    }
    total
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let http_dfa = AcDfa::build(HTTP_PATTERNS);
    let dna_dfa = AcDfa::build(DNA_PATTERNS);

    let http_corpus = build_http_corpus(28 * 1024);
    let dna_corpus = build_dna_corpus(24 * 1024);

    // Cross-check exact equivalence against naive multi-pattern search on prefixes
    let check_http = http_dfa.scan_and_digest(&http_corpus[..1024], 1);
    if check_http.match_count != naive_count(HTTP_PATTERNS, &http_corpus[..1024]) {
        return 0xDEAD_0001;
    }
    let check_dna = dna_dfa.scan_and_digest(&dna_corpus[..1024], 2);
    if check_dna.match_count != naive_count(DNA_PATTERNS, &dna_corpus[..1024]) {
        return 0xDEAD_0002;
    }

    let r_http = http_dfa.scan_and_digest(&http_corpus, 0x1111_2222_3333_4444);
    let r_dna = dna_dfa.scan_and_digest(&dna_corpus, 0x5555_6666_7777_8888);

    let mut summary = [0u64; 6];
    summary[0] = r_http.match_count;
    summary[1] = r_http.digest;
    summary[2] = r_http.num_states as u64;
    summary[3] = r_dna.match_count;
    summary[4] = r_dna.digest;
    summary[5] = r_dna.num_states as u64;

    let bytes = unsafe {
        core::slice::from_raw_parts(summary.as_ptr() as *const u8, core::mem::size_of_val(&summary))
    };
    xxh3_64(bytes)
}
