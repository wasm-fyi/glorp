#![no_std]

extern crate alloc;

mod alloc_bump;
mod pem_scanner;

use alloc::vec::Vec;
use alloc_bump::reset_heap;
use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use core::panic::PanicInfo;
use pem_scanner::{scan_pem_stream, BlockStatus};
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn push_der_cert_body(out: &mut Vec<u8>, seed: u64, payload_bytes: usize) {
    let mut s = seed ^ 0x9e3779b97f4a7c15;
    let total_len = payload_bytes;
    out.push(0x30);
    if total_len < 128 {
        out.push(total_len as u8);
    } else if total_len < 256 {
        out.push(0x81);
        out.push(total_len as u8);
    } else {
        out.push(0x82);
        out.push((total_len >> 8) as u8);
        out.push((total_len & 0xff) as u8);
    }
    for i in 0..total_len {
        s = s.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        out.push(((s >> 32) as u8) ^ (i as u8));
    }
}

fn append_pem_block(
    stream: &mut Vec<u8>,
    label: &[u8],
    end_label: &[u8],
    der: &[u8],
    crlf: bool,
    with_headers: bool,
    corrupt_b64: bool,
) {
    let nl: &[u8] = if crlf { b"\r\n" } else { b"\n" };
    stream.extend_from_slice(b"-----BEGIN ");
    stream.extend_from_slice(label);
    stream.extend_from_slice(b"-----");
    stream.extend_from_slice(nl);
    if with_headers {
        stream.extend_from_slice(b"Proc-Type: 4,ENCRYPTED");
        stream.extend_from_slice(nl);
        stream.extend_from_slice(b"DEK-Info: AES-128-CBC,0123456789ABCDEF0123456789ABCDEF");
        stream.extend_from_slice(nl);
        stream.extend_from_slice(nl);
    }
    let b64 = STANDARD.encode(der);
    let bytes = b64.as_bytes();
    for (idx, chunk) in bytes.chunks(64).enumerate() {
        if corrupt_b64 && idx == 0 && !chunk.is_empty() {
            stream.push(b'@');
            stream.extend_from_slice(&chunk[1..]);
        } else {
            stream.extend_from_slice(chunk);
        }
        stream.extend_from_slice(nl);
    }
    stream.extend_from_slice(b"-----END ");
    stream.extend_from_slice(end_label);
    stream.extend_from_slice(b"-----");
    stream.extend_from_slice(nl);
}

fn build_synthetic_pem_bundle(variant: u32) -> Vec<u8> {
    let mut stream = Vec::with_capacity(64 * 1024);
    let mut der = Vec::with_capacity(1024);

    let labels: [&[u8]; 4] = [
        b"CERTIFICATE",
        b"X509 CRL",
        b"RSA PRIVATE KEY",
        b"PUBLIC KEY",
    ];

    for idx in 0..48u32 {
        // Interleave commentary & decoy dashes to stress simd128 dash scanner
        if idx % 3 == 0 {
            stream.extend_from_slice(b"# Subject: CN=node-");
            stream.push(b'0' + (idx % 10) as u8);
            stream.extend_from_slice(b".internal -- issuer-ca --- serial=0xdeadbeef\n");
        }
        der.clear();
        let size = 180 + ((idx as usize * 37 + variant as usize * 19) % 700);
        push_der_cert_body(&mut der, (variant as u64) << 32 | idx as u64, size);

        let lbl = labels[(idx as usize) % labels.len()];
        let crlf = (idx + variant) % 2 == 1;
        let with_headers = idx % 7 == 2;
        let mismatch = idx == 19;
        let corrupt = idx == 33;
        let end_lbl = if mismatch { b"PUBLIC KEY" } else { lbl };

        append_pem_block(&mut stream, lbl, end_lbl, &der, crlf, with_headers, corrupt);
    }

    // Trailing truncated BEGIN block
    if variant == 2 {
        stream.extend_from_slice(b"-----BEGIN CERTIFICATE-----\nMIIB\n");
    }

    stream
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut hasher = Xxh64::new(0x50454d5f58353039);
    for variant in 0..4u32 {
        let bundle = build_synthetic_pem_bundle(variant);
        let stats = scan_pem_stream(&bundle);

        hasher.update(&(stats.blocks.len() as u32).to_le_bytes());
        hasher.update(&stats.dash_runs_seen.to_le_bytes());
        hasher.update(&stats.garbage_bytes_skipped.to_le_bytes());

        for blk in &stats.blocks {
            let status_code: u8 = match blk.status {
                BlockStatus::ValidDer => 1,
                BlockStatus::ValidNonDer => 2,
                BlockStatus::LabelMismatch => 3,
                BlockStatus::InvalidBase64 => 4,
                BlockStatus::MissingEnd => 5,
            };
            hasher.update(&[status_code]);
            hasher.update(&bundle[blk.label_start..blk.label_start + blk.label_len]);
            hasher.update(&(blk.payload_start as u32).to_le_bytes());
            hasher.update(&(blk.payload_end as u32).to_le_bytes());
            hasher.update(&blk.header_count.to_le_bytes());
            hasher.update(&[(blk.der_tag as i32) as u8]);
            hasher.update(&(blk.der_declared_len as u32).to_le_bytes());
            hasher.update(&(blk.decoded_len as u32).to_le_bytes());
            hasher.update(&blk.decoded_checksum.to_le_bytes());
        }
    }

    hasher.digest()
}
