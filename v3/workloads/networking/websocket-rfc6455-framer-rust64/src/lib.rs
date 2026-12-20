#![no_std]

extern crate alloc;

mod alloc_bump;
mod frame;
mod handshake;
mod utf8;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh64::xxh64;

use crate::frame::{encode_frame, DecodeError, Opcode, WsDecoder, WsEvent};
use crate::handshake::compute_accept_key;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn fill_pattern(len: usize, seed: u64) -> Vec<u8> {
    let mut out = Vec::with_capacity(len);
    let mut s = seed ^ 0x9E37_79B9_7F4A_7C15;
    for i in 0..len {
        s = s
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407 ^ (i as u64));
        out.push((s >> 24) as u8);
    }
    out
}

fn run_session() -> u64 {
    let mut digest_buf: Vec<u8> = Vec::with_capacity(4096);

    // 1. Verify RFC 6455 §4.2.2 canonical handshake vector + secondary session keys
    let accept0 = compute_accept_key(b"dGhlIHNhbXBsZSBub25jZQ==");
    assert_eq!(accept0.as_bytes(), b"s3pPLMBiTxaQ9kYGzzhZRbK+xOo=");
    digest_buf.extend_from_slice(accept0.as_bytes());
    for extra in [b"x3JJHMbDL1EzLkh9GBhXDw==".as_slice(), b"AQIDBAUGBwgJCgsMDQ4PEA==".as_slice()] {
        let acc = compute_accept_key(extra);
        digest_buf.extend_from_slice(acc.as_bytes());
    }

    // 2. Build a realistic chunked WebSocket wire stream:
    //    - Fragmented UTF-8 text split mid-4-byte emoji (U+1F680 🚀 = F0 9F 9A 80)
    //    - Interleaved masked Ping (control frame inside fragmented Text!)
    //    - 16-bit extended masked Binary frame (4096 bytes)
    //    - 64-bit extended masked Binary frame (70,000 bytes)
    //    - Unmasked Pong + Close(1000, "session-done ✓")
    let mut wire: Vec<u8> = Vec::new();
    let utf8_msg = "RFC6455 stream: αβγδ 🚀🔥 WebAssembly framing test — complete!".as_bytes();
    // Split right inside the 4-byte emoji (after "αβγδ " + 2 bytes of 🚀)
    let split1 = utf8_msg.iter().position(|&b| b == 0xF0).unwrap() + 2;
    let split2 = split1 + 11;

    wire.extend_from_slice(&encode_frame(
        false,
        Opcode::Text,
        Some([0x37, 0xFA, 0x21, 0x3D]),
        &utf8_msg[..split1],
    ));
    // Interleaved Ping mid-fragmentation
    wire.extend_from_slice(&encode_frame(
        true,
        Opcode::Ping,
        Some([0xAA, 0xBB, 0xCC, 0xDD]),
        b"heartbeat-42",
    ));
    wire.extend_from_slice(&encode_frame(
        false,
        Opcode::Continuation,
        Some([0x12, 0x34, 0x56, 0x78]),
        &utf8_msg[split1..split2],
    ));
    wire.extend_from_slice(&encode_frame(
        true,
        Opcode::Continuation,
        Some([0x9A, 0xBC, 0xDE, 0xF0]),
        &utf8_msg[split2..],
    ));

    // 16-bit extended length (4096 bytes)
    let bin16 = fill_pattern(4096, 0x1616_1616);
    wire.extend_from_slice(&encode_frame(
        true,
        Opcode::Binary,
        Some([0x55, 0x66, 0x77, 0x88]),
        &bin16,
    ));

    // 64-bit extended length (70000 bytes)
    let bin64 = fill_pattern(70_000, 0x6464_6464);
    wire.extend_from_slice(&encode_frame(
        true,
        Opcode::Binary,
        Some([0xDE, 0xAD, 0xBE, 0xEF]),
        &bin64,
    ));

    // Unmasked Pong + Close frame (code 1000 + UTF-8 reason)
    wire.extend_from_slice(&encode_frame(true, Opcode::Pong, None, b"pong-ack"));
    let mut close_payload = Vec::new();
    close_payload.extend_from_slice(&1000u16.to_be_bytes());
    close_payload.extend_from_slice("normal-closure ✓".as_bytes());
    wire.extend_from_slice(&encode_frame(
        true,
        Opcode::Close,
        Some([0x0F, 0x1E, 0x2D, 0x3C]),
        &close_payload,
    ));

    // Feed stream in awkward prime-sized chunks (13, 7, 29, 103...) to exercise header/mask/UTF-8 boundaries
    let mut decoder = WsDecoder::new(128 * 1024);
    let mut events: Vec<WsEvent> = Vec::new();
    let chunk_sizes = [3usize, 1, 7, 13, 29, 61, 127, 251, 509, 1021];
    let mut off = 0usize;
    let mut cidx = 0usize;
    while off < wire.len() {
        let step = chunk_sizes[cidx % chunk_sizes.len()].min(wire.len() - off);
        decoder.feed(&wire[off..off + step], &mut events).unwrap();
        decoder.flush_zero_len(&mut events).unwrap();
        off += step;
        cidx += 1;
    }

    assert_eq!(events.len(), 6);
    for ev in &events {
        match ev {
            WsEvent::Ping(p) => {
                assert_eq!(p.as_slice(), b"heartbeat-42");
                digest_buf.extend_from_slice(p);
            }
            WsEvent::Pong(p) => {
                assert_eq!(p.as_slice(), b"pong-ack");
                digest_buf.extend_from_slice(p);
            }
            WsEvent::Text(t) => {
                assert_eq!(t.as_slice(), utf8_msg);
                digest_buf.extend_from_slice(t);
            }
            WsEvent::Binary(b) => {
                if b.len() == 4096 {
                    assert_eq!(b.as_slice(), bin16.as_slice());
                } else {
                    assert_eq!(b.len(), 70_000);
                    assert_eq!(b.as_slice(), bin64.as_slice());
                }
                let h = xxh64(b, 0x1111);
                digest_buf.extend_from_slice(&h.to_le_bytes());
            }
            WsEvent::Close { code, reason } => {
                assert_eq!(*code, Some(1000));
                assert_eq!(reason.as_slice(), "normal-closure ✓".as_bytes());
                digest_buf.extend_from_slice(&code.unwrap().to_le_bytes());
                digest_buf.extend_from_slice(reason);
            }
        }
    }

    // 3. Negative protocol compliance checks
    let bad_cases: [(&[u8], DecodeError); 4] = [
        // Fragmented Ping (FIN=0, opcode=0x9)
        (&[0x09, 0x00], DecodeError::FragmentedControl),
        // Non-minimal 16-bit length (len7=126, ext=100)
        (&[0x82, 0x7E, 0x00, 100], DecodeError::NonMinimalLength),
        // Invalid close code 1005 (0x03ED)
        (&[0x88, 0x02, 0x03, 0xED], DecodeError::InvalidCloseCode),
        // UTF-8 surrogate U+D800 (ED A0 80) in Text frame
        (&[0x81, 0x03, 0xED, 0xA0, 0x80], DecodeError::InvalidUtf8),
    ];

    for (raw, expected_err) in bad_cases {
        let mut d = WsDecoder::new(65536);
        let mut ev = Vec::new();
        let res = d.feed(raw, &mut ev);
        assert_eq!(res, Err(expected_err));
        digest_buf.push(expected_err as u8);
    }

    digest_buf.extend_from_slice(&decoder.frames_decoded.to_le_bytes());
    digest_buf.extend_from_slice(&decoder.bytes_unmasked.to_le_bytes());

    xxh64(&digest_buf, 0x6455_6455_0001_u64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();
    run_session()
}
