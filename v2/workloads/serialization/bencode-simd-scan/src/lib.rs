#![no_std]
extern crate alloc;

mod arena;
mod scalar_ref;
mod simd_scan;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh64::xxh64;

use crate::arena::reset_arena;
use crate::scalar_ref::scan_bencode_scalar;
use crate::simd_scan::{scan_bencode_simd, ScanError, ScanOutput, TokenKind};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

struct BencodeBuilder {
    buf: Vec<u8>,
}

impl BencodeBuilder {
    fn new(cap: usize) -> Self {
        Self { buf: Vec::with_capacity(cap) }
    }
    fn push_raw(&mut self, b: &[u8]) {
        self.buf.extend_from_slice(b);
    }
    fn push_bytes(&mut self, s: &[u8]) {
        let mut tmp = [0u8; 24];
        let mut n = s.len();
        let mut idx = 0;
        if n == 0 {
            self.buf.push(b'0');
        } else {
            while n > 0 {
                tmp[idx] = b'0' + (n % 10) as u8;
                n /= 10;
                idx += 1;
            }
            for k in (0..idx).rev() {
                self.buf.push(tmp[k]);
            }
        }
        self.buf.push(b':');
        self.buf.extend_from_slice(s);
    }
    fn push_int(&mut self, v: i64) {
        self.buf.push(b'i');
        if v == 0 {
            self.buf.push(b'0');
        } else {
            let mut val = if v < 0 {
                self.buf.push(b'-');
                v.wrapping_neg() as u64
            } else {
                v as u64
            };
            let mut tmp = [0u8; 24];
            let mut idx = 0;
            while val > 0 {
                tmp[idx] = b'0' + (val % 10) as u8;
                val /= 10;
                idx += 1;
            }
            for k in (0..idx).rev() {
                self.buf.push(tmp[k]);
            }
        }
        self.buf.push(b'e');
    }
    fn into_bytes(self) -> Vec<u8> {
        self.buf
    }
}

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

fn build_torrent_metainfo(seed: u64, num_files: usize, num_pieces: usize) -> Vec<u8> {
    let mut rng = seed;
    let mut b = BencodeBuilder::new(8192);
    b.push_raw(b"d");

    b.push_bytes(b"announce");
    b.push_bytes(b"udp://tracker.glorp.example:6969/announce");

    b.push_bytes(b"announce-list");
    b.push_raw(b"ll");
    b.push_bytes(b"https://t1.example/announce");
    b.push_raw(b"el");
    b.push_bytes(b"udp://t2.example:80/announce");
    b.push_raw(b"ee");

    b.push_bytes(b"comment");
    // Embed structural characters 'i', 'l', 'd', 'e', ':' inside byte-string payload!
    b.push_bytes(b"deliberate:embedded:i123e:l4:spame:d1:ae");

    b.push_bytes(b"creation date");
    b.push_int(1_734_567_890 + (seed as i64) * 31);

    b.push_bytes(b"info");
    b.push_raw(b"d");

    b.push_bytes(b"files");
    b.push_raw(b"l");
    for idx in 0..num_files {
        let sz = 4096 + ((splitmix64(&mut rng) & 0xFFFFF) as i64);
        b.push_raw(b"d");
        b.push_bytes(b"length");
        b.push_int(sz);
        b.push_bytes(b"path");
        b.push_raw(b"l");
        b.push_bytes(b"data");
        let mut name_buf = [0u8; 32];
        let mut len_w = 0usize;
        for &c in b"chunk_i_l_d_e_" {
            name_buf[len_w] = c;
            len_w += 1;
        }
        name_buf[len_w] = b'0' + ((idx / 10) % 10) as u8;
        name_buf[len_w + 1] = b'0' + (idx % 10) as u8;
        name_buf[len_w + 2] = b'.';
        name_buf[len_w + 3] = b'b';
        name_buf[len_w + 4] = b'i';
        name_buf[len_w + 5] = b'n';
        b.push_bytes(&name_buf[..len_w + 6]);
        b.push_raw(b"ee");
    }
    b.push_raw(b"e");

    b.push_bytes(b"name");
    b.push_bytes(b"glorp-corpus-v2");

    b.push_bytes(b"piece length");
    b.push_int(262_144);

    // Binary SHA-1 pieces array intentionally spiked with Bencode structural delimiter bytes!
    let mut pieces = Vec::with_capacity(num_pieces * 20);
    for p in 0..num_pieces * 20 {
        let v = splitmix64(&mut rng);
        let byte = match p % 11 {
            0 => b'i',
            2 => b'e',
            4 => b'd',
            6 => b'l',
            8 => b':',
            _ => (v & 0xFF) as u8,
        };
        pieces.push(byte);
    }
    b.push_bytes(b"pieces");
    b.push_bytes(&pieces);

    b.push_bytes(b"private");
    b.push_int(-1); // negative int test
    b.push_raw(b"ee");
    b.into_bytes()
}

fn build_dht_messages(count: usize) -> Vec<u8> {
    let mut rng = 0x517C_C1B7_2722_0A95u64;
    let mut b = BencodeBuilder::new(4096);
    b.push_raw(b"l");
    for i in 0..count {
        b.push_raw(b"d");
        b.push_bytes(b"a");
        b.push_raw(b"d");
        b.push_bytes(b"id");
        let mut id = [0u8; 20];
        for j in 0..20 {
            id[j] = (splitmix64(&mut rng) & 0xFF) as u8;
        }
        b.push_bytes(&id);
        b.push_bytes(b"port");
        b.push_int(6881 + (i as i64 % 17));
        b.push_raw(b"e");
        b.push_bytes(b"q");
        b.push_bytes(if (i & 1) == 0 { b"get_peers" } else { b"find_node" });
        b.push_bytes(b"t");
        b.push_bytes(b"aa");
        b.push_bytes(b"y");
        b.push_bytes(b"q");
        b.push_raw(b"e");
    }
    b.push_raw(b"e");
    b.into_bytes()
}

type ScannerFn = fn(&[u8]) -> Result<ScanOutput, ScanError>;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_arena();

    // Function pointer table ensures reference-types indirect dispatch
    let scanners: [ScannerFn; 2] = [scan_bencode_simd, scan_bencode_scalar];

    let corpora = [
        build_torrent_metainfo(1, 24, 64),
        build_torrent_metainfo(2, 48, 128),
        build_dht_messages(64),
    ];

    let mut acc: u64 = 0xCBF2_9CE4_8422_2325;

    for payload in &corpora {
        let out_simd = match scanners[0](payload) {
            Ok(v) => v,
            Err(_) => return 0xDEAD_0001,
        };
        let out_scalar = match scanners[1](payload) {
            Ok(v) => v,
            Err(_) => return 0xDEAD_0002,
        };

        if out_simd.spans != out_scalar.spans
            || out_simd.max_depth != out_scalar.max_depth
            || out_simd.total_string_bytes != out_scalar.total_string_bytes
        {
            return 0xDEAD_0003;
        }

        acc ^= (out_simd.spans.len() as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        acc = acc.rotate_left(7) ^ (out_simd.max_depth as u64);
        acc ^= out_simd.total_string_bytes as u64;

        for sp in &out_simd.spans {
            acc = acc.wrapping_mul(1099511628211) ^ ((sp.kind as u64) << 32) ^ ((sp.depth as u64) << 16) ^ (sp.start as u64) ^ (sp.end as u64);
            if sp.kind == TokenKind::Bytes {
                let slice = &payload[sp.start as usize..sp.end as usize];
                acc ^= xxh64(slice, 0x1234);
            }
        }
    }

    // Strict negative validation checks
    let invalid_cases: [&[u8]; 6] = [
        b"i-0e",
        b"i01e",
        b"02:a",
        b"d3:key",
        b"di1e1:ae",
        b"1:ab",
    ];
    for case in invalid_cases {
        if scanners[0](case).is_ok() || scanners[1](case).is_ok() {
            return 0xDEAD_0004;
        }
        acc = acc.wrapping_mul(1099511628211) ^ 0x5A;
    }

    acc
}
