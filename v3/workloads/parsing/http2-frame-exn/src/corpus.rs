use crate::h2::H2_PREFACE;
use crate::hpack::{encode_hpack_indexed, encode_hpack_lit_inc};

pub fn push_frame(out: &mut Vec<u8>, ftype: u8, flags: u8, stream_id: u32, payload: &[u8]) {
    let len = payload.len();
    out.push(((len >> 16) & 0xFF) as u8);
    out.push(((len >> 8) & 0xFF) as u8);
    out.push((len & 0xFF) as u8);
    out.push(ftype);
    out.push(flags);
    out.extend_from_slice(&(stream_id & 0x7FFF_FFFF).to_be_bytes());
    out.extend_from_slice(payload);
}

pub fn build_valid_session() -> Vec<u8> {
    let mut s = Vec::new();
    s.extend_from_slice(H2_PREFACE);

    // 1. SETTINGS: MAX_CONCURRENT_STREAMS=128, INITIAL_WINDOW_SIZE=131072, MAX_FRAME_SIZE=32768
    let mut settings = Vec::new();
    settings.extend_from_slice(&3u16.to_be_bytes());
    settings.extend_from_slice(&128u32.to_be_bytes());
    settings.extend_from_slice(&4u16.to_be_bytes());
    settings.extend_from_slice(&131072u32.to_be_bytes());
    settings.extend_from_slice(&5u16.to_be_bytes());
    settings.extend_from_slice(&32768u32.to_be_bytes());
    push_frame(&mut s, 0x4, 0x0, 0, &settings);

    // SETTINGS ACK
    push_frame(&mut s, 0x4, 0x1, 0, &[]);

    // 2. Stream 1: HEADERS + CONTINUATION (GET /api/v3/bench)
    let mut hblk = Vec::new();
    encode_hpack_indexed(&mut hblk, 2); // :method: GET
    encode_hpack_indexed(&mut hblk, 7); // :scheme: https
    encode_hpack_lit_inc(&mut hblk, 1, b"", b"api.glorp.wasm.fyi");
    encode_hpack_lit_inc(&mut hblk, 4, b"", b"/v3/http2-bench");
    encode_hpack_lit_inc(&mut hblk, 58, b"", b"glorp-h2-client/3.0");
    encode_hpack_lit_inc(&mut hblk, 0, b"x-trace-id", b"trace-9941-abc");

    let split = hblk.len() / 2;
    // HEADERS without END_HEADERS, with PRIORITY (0x20)
    let mut hdr_pay = Vec::new();
    hdr_pay.extend_from_slice(&0u32.to_be_bytes());
    hdr_pay.push(15); // weight
    hdr_pay.extend_from_slice(&hblk[..split]);
    push_frame(&mut s, 0x1, 0x20, 1, &hdr_pay);

    // CONTINUATION with END_HEADERS (0x04)
    push_frame(&mut s, 0x9, 0x04, 1, &hblk[split..]);

    // 3. Stream 3: POST with PADDED HEADERS + PADDED DATA
    let mut hblk3 = Vec::new();
    encode_hpack_indexed(&mut hblk3, 3); // :method: POST
    encode_hpack_indexed(&mut hblk3, 7); // :scheme: https
    encode_hpack_indexed(&mut hblk3, 62); // dynamic table ref!
    encode_hpack_lit_inc(&mut hblk3, 31, b"", b"application/octet-stream");
    let mut hdr3 = Vec::new();
    hdr3.push(4); // pad_len = 4
    hdr3.extend_from_slice(&hblk3);
    hdr3.extend_from_slice(&[0u8; 4]);
    push_frame(&mut s, 0x1, 0x08 | 0x04, 3, &hdr3);

    // PADDED DATA on stream 3
    let mut data3 = Vec::new();
    data3.push(6); // pad_len
    data3.extend_from_slice(b"{\"workload\":\"http2-frame-exn\",\"tier\":\"v3\",\"ok\":true}");
    data3.extend_from_slice(&[0u8; 6]);
    push_frame(&mut s, 0x0, 0x08 | 0x01, 3, &data3);

    // 4. PING + WINDOW_UPDATE + GOAWAY
    push_frame(&mut s, 0x6, 0x0, 0, b"GLORPH2!");
    push_frame(&mut s, 0x8, 0x0, 0, &65536u32.to_be_bytes());
    let mut goaway = Vec::new();
    goaway.extend_from_slice(&3u32.to_be_bytes());
    goaway.extend_from_slice(&0u32.to_be_bytes());
    push_frame(&mut s, 0x7, 0x0, 0, &goaway);

    s
}

pub fn build_corrupt_cases() -> Vec<(Vec<u8>, u32)> {
    let mut cases = Vec::new();

    // 1. DATA on stream 0 -> PROTOCOL_ERROR (tag 0x9...)
    let mut c1 = Vec::new();
    push_frame(&mut c1, 0x0, 0x0, 0, b"bad");
    cases.push((c1, 0x9));

    // 2. DATA padding overflow (pad_len >= payload_len) -> PROTOCOL_ERROR (0x9...)
    let mut c2 = Vec::new();
    push_frame(&mut c2, 0x0, 0x08, 1, &[10, 1, 2, 3]);
    cases.push((c2, 0x9));

    // 3. SETTINGS on non-zero stream -> PROTOCOL_ERROR (0x9...)
    let mut c3 = Vec::new();
    push_frame(&mut c3, 0x4, 0x0, 3, &[0, 1, 0, 0, 16, 0]);
    cases.push((c3, 0x9));

    // 4. SETTINGS ACK with non-zero length -> FRAME_SIZE_ERROR (0xA...)
    let mut c4 = Vec::new();
    push_frame(&mut c4, 0x4, 0x1, 0, &[0, 1, 0, 0, 0, 1]);
    cases.push((c4, 0xA));

    // 5. PING with length != 8 -> FRAME_SIZE_ERROR (0xA...)
    let mut c5 = Vec::new();
    push_frame(&mut c5, 0x6, 0x0, 0, b"short");
    cases.push((c5, 0xA));

    // 6. SETTINGS_MAX_FRAME_SIZE < 16384 -> PROTOCOL_ERROR (0x9...)
    let mut c6 = Vec::new();
    let mut s6 = Vec::new();
    s6.extend_from_slice(&5u16.to_be_bytes());
    s6.extend_from_slice(&4096u32.to_be_bytes());
    push_frame(&mut c6, 0x4, 0x0, 0, &s6);
    cases.push((c6, 0x9));

    // 7. SETTINGS_INITIAL_WINDOW_SIZE > 0x7FFFFFFF -> FLOW_CONTROL_ERROR (0xB...)
    let mut c7 = Vec::new();
    let mut s7 = Vec::new();
    s7.extend_from_slice(&4u16.to_be_bytes());
    s7.extend_from_slice(&0x8000_0001u32.to_be_bytes());
    push_frame(&mut c7, 0x4, 0x0, 0, &s7);
    cases.push((c7, 0xB));

    // 8. HPACK out-of-range static/dynamic index -> COMPRESSION_ERROR (0xC...)
    let mut c8 = Vec::new();
    push_frame(&mut c8, 0x1, 0x04, 1, &[0xFF, 0x7F]);
    cases.push((c8, 0xC));

    cases
}
