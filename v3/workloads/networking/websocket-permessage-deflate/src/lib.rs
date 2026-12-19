mod pmce;
mod simd_mask;
mod ws_frame;

use crc32fast::Hasher as Crc32;
use pmce::{ContextMode, PmceCodec};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use simd_mask::scan_payload_relaxed;
use ws_frame::{compute_ws_accept_key, decode_ws_frame, encode_ws_frame, OpCode, WsFrame};
use xxhash_rust::xxh64::xxh64;

fn build_telemetry_payload(rng: &mut ChaCha8Rng, msg_idx: usize) -> Vec<u8> {
    let topics = [
        "telemetry.edge.ingress",
        "orderbook.l2.snapshot",
        "metrics.wasm.runtime",
        "control.session.keepalive",
    ];
    let topic = topics[msg_idx % topics.len()];
    let mut out = Vec::with_capacity(768);
    let header = format!(
        "{{\"seq\":{},\"topic\":\"{}\",\"epoch\":{},\"samples\":[",
        msg_idx,
        topic,
        1700000000 + msg_idx * 15
    );
    out.extend_from_slice(header.as_bytes());
    for j in 0..18 {
        let v = (rng.next_u32() % 1000) as i32 - 500;
        let q = (rng.next_u32() % 100) as u32;
        if j > 0 {
            out.push(b',');
        }
        let item = format!("{{\"id\":{},\"delta\":{},\"q\":{}}}", j, v, q);
        out.extend_from_slice(item.as_bytes());
    }
    out.extend_from_slice(b"],\"flags\":[\"pmce\",\"takeover\"]}");
    out
}

#[inline(never)]
fn process_ws_stream_step(
    wire: &[u8],
    pos: usize,
    rx_pmce: &mut PmceCodec,
    reasm: &mut Vec<u8>,
    in_compressed_msg: &mut bool,
    expected_plain: &[Vec<u8>],
    msg_cursor: &mut usize,
    acc: u64,
) -> u64 {
    if pos >= wire.len() {
        return acc;
    }

    let (frame, used) = decode_ws_frame(&wire[pos..]).expect("valid ws frame");
    let mut next_acc = acc;

    match frame.opcode {
        OpCode::Ping => {
            let mut crc = Crc32::new();
            crc.update(&frame.payload);
            next_acc ^= u64::from(crc.finalize());
        }
        OpCode::Text | OpCode::Binary => {
            *in_compressed_msg = frame.rsv1;
            reasm.clear();
            reasm.extend_from_slice(&frame.payload);
            if frame.fin {
                let decoded = if *in_compressed_msg {
                    rx_pmce.decompress_message(reasm).expect("pmce inflate")
                } else {
                    reasm.clone()
                };
                if decoded != expected_plain[*msg_cursor] {
                    core::arch::wasm32::unreachable();
                }
                let (non_ascii, dot_sum) = scan_payload_relaxed(&decoded);
                next_acc = xxh64(
                    &decoded,
                    next_acc ^ ((u64::from(non_ascii) << 32) | u64::from(dot_sum)),
                );
                *msg_cursor += 1;
            }
        }
        OpCode::Continuation => {
            // RFC 7692: RSV1 MUST be 0 on continuation frames
            if frame.rsv1 {
                core::arch::wasm32::unreachable();
            }
            reasm.extend_from_slice(&frame.payload);
            if frame.fin {
                let decoded = if *in_compressed_msg {
                    rx_pmce.decompress_message(reasm).expect("pmce inflate")
                } else {
                    reasm.clone()
                };
                if decoded != expected_plain[*msg_cursor] {
                    core::arch::wasm32::unreachable();
                }
                let (non_ascii, dot_sum) = scan_payload_relaxed(&decoded);
                next_acc = xxh64(
                    &decoded,
                    next_acc ^ ((u64::from(non_ascii) << 32) | u64::from(dot_sum)),
                );
                *msg_cursor += 1;
                *in_compressed_msg = false;
            }
        }
        OpCode::Close | OpCode::Pong => {
            next_acc = xxh64(&frame.payload, next_acc ^ 0xC105E);
        }
    }

    process_ws_stream_step(
        wire,
        pos + used,
        rx_pmce,
        reasm,
        in_compressed_msg,
        expected_plain,
        msg_cursor,
        next_acc,
    )
}

fn run_pmce_session(mode: ContextMode, seed: u64) -> u64 {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut tx_pmce = PmceCodec::new(mode);
    let mut rx_pmce = PmceCodec::new(mode);

    // Verify RFC 6455 Sec-WebSocket-Accept handshake
    let accept = compute_ws_accept_key(b"dGhlIHNhbXBsZSBub25jZQ==");
    if &accept != b"s3pPLMBiTxaQ9kYGzzhZRbK+xOo=" {
        core::arch::wasm32::unreachable();
    }

    let mut expected_plain = Vec::with_capacity(20);
    let mut wire = Vec::with_capacity(16384);

    for m in 0..20 {
        let plain = build_telemetry_payload(&mut rng, m);
        let compressed = tx_pmce.compress_message(&plain);
        expected_plain.push(plain);

        // Fragment compressed message into 2 or 3 WebSocket frames, interleaved with a Ping
        let n_frags = 1 + (m % 3);
        let mut off = 0usize;
        for f in 0..n_frags {
            let is_last = f + 1 == n_frags;
            let take = if is_last {
                compressed.len() - off
            } else {
                (compressed.len() - off) / (n_frags - f)
            };
            let mask_key = rng.next_u32().to_le_bytes();
            let frame = WsFrame {
                fin: is_last,
                rsv1: f == 0,
                opcode: if f == 0 { OpCode::Text } else { OpCode::Continuation },
                masked: true,
                mask_key,
                payload: compressed[off..off + take].to_vec(),
            };
            wire.extend_from_slice(&encode_ws_frame(&frame));
            off += take;

            if m % 5 == 0 && f == 0 && !is_last {
                let ping = WsFrame {
                    fin: true,
                    rsv1: false,
                    opcode: OpCode::Ping,
                    masked: true,
                    mask_key: [0x12, 0x34, 0x56, 0x78],
                    payload: b"hb-pmce".to_vec(),
                };
                wire.extend_from_slice(&encode_ws_frame(&ping));
            }
        }
    }

    let close_frame = WsFrame {
        fin: true,
        rsv1: false,
        opcode: OpCode::Close,
        masked: true,
        mask_key: [0x9A, 0xBC, 0xDE, 0xF0],
        payload: 1000u16.to_be_bytes().to_vec(),
    };
    wire.extend_from_slice(&encode_ws_frame(&close_frame));

    let mut reasm = Vec::with_capacity(2048);
    let mut in_compressed = false;
    let mut msg_cursor = 0usize;
    let digest = process_ws_stream_step(
        &wire,
        0,
        &mut rx_pmce,
        &mut reasm,
        &mut in_compressed,
        &expected_plain,
        &mut msg_cursor,
        0x7692_6455_0000_0001,
    );

    if msg_cursor != expected_plain.len() {
        core::arch::wasm32::unreachable();
    }

    let stats = [
        digest,
        tx_pmce.total_in_bytes,
        tx_pmce.total_wire_bytes,
        (u64::from(tx_pmce.messages_compressed) << 32) | u64::from(rx_pmce.messages_decompressed),
    ];
    let mut bytes = [0u8; 32];
    for (k, &w) in stats.iter().enumerate() {
        bytes[k * 8..(k + 1) * 8].copy_from_slice(&w.to_le_bytes());
    }
    xxh64(&bytes, seed)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let h_takeover = run_pmce_session(ContextMode::Takeover, 0x7692_0001_AAAA_BBBB);
    let h_no_takeover = run_pmce_session(ContextMode::NoTakeover, 0x7692_0002_CCCC_DDDD);
    h_takeover ^ h_no_takeover.rotate_left(19)
}
