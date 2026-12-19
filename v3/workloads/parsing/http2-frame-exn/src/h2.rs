use bytes::Buf;
use xxhash_rust::xxh64::xxh64;

use crate::hpack::HpackDecoder;

extern "C" {
    fn h2_validate_frame_exn(hdr_ptr: *const u8, max_frame_size: i32, avail: i32) -> i32;
    fn h2_check_setting_exn(id: i32, val: i32, cur_win: i32) -> i32;
}

pub const H2_PREFACE: &[u8] = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n";

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum StreamState {
    Open,
    HalfClosedRemote,
    Closed,
}

pub struct H2SessionResult {
    pub frames_parsed: u32,
    pub headers_decoded: u32,
    pub data_bytes: u32,
    pub open_streams: u32,
    pub conn_window: i64,
    pub digest: u64,
    pub exn_code: i32,
}

pub fn parse_h2_stream(stream: &[u8], expect_preface: bool) -> H2SessionResult {
    let mut pos = 0usize;
    let mut h = 14695981039346656037u64;

    if expect_preface {
        if stream.len() < H2_PREFACE.len() || &stream[..H2_PREFACE.len()] != H2_PREFACE {
            return H2SessionResult {
                frames_parsed: 0,
                headers_decoded: 0,
                data_bytes: 0,
                open_streams: 0,
                conn_window: 65535,
                digest: 0,
                exn_code: -0x7000_0001,
            };
        }
        pos += H2_PREFACE.len();
    }

    let mut max_frame_size = 16384i32;
    let mut conn_window: i64 = 65535;
    let mut hpack = HpackDecoder::new(4096);
    let mut frames_parsed = 0u32;
    let mut headers_decoded = 0u32;
    let mut data_bytes = 0u32;
    let mut streams: Vec<(u32, StreamState, i64)> = Vec::new();
    let mut pending_header_stream: Option<u32> = None;
    let mut pending_header_buf: Vec<u8> = Vec::new();

    while pos < stream.len() {
        let avail = (stream.len() - pos) as i32;
        let pay_len_or_exn = unsafe {
            h2_validate_frame_exn(stream[pos..].as_ptr(), max_frame_size, avail)
        };
        if pay_len_or_exn < 0 {
            return H2SessionResult {
                frames_parsed,
                headers_decoded,
                data_bytes,
                open_streams: streams.len() as u32,
                conn_window,
                digest: h,
                exn_code: pay_len_or_exn,
            };
        }

        let len = pay_len_or_exn as usize;
        let ftype = stream[pos + 3];
        let flags = stream[pos + 4];
        let mut sid_slice = &stream[pos + 5..pos + 9];
        let sid = sid_slice.get_u32() & 0x7FFF_FFFF;
        let payload = &stream[pos + 9..pos + 9 + len];

        // Enforce CONTINUATION state machine (RFC 9113 Section 6.10)
        if let Some(exp_sid) = pending_header_stream {
            if ftype != 0x9 || sid != exp_sid {
                return H2SessionResult {
                    frames_parsed,
                    headers_decoded,
                    data_bytes,
                    open_streams: streams.len() as u32,
                    conn_window,
                    digest: h,
                    exn_code: -0x7000_0002,
                };
            }
        } else if ftype == 0x9 {
            return H2SessionResult {
                frames_parsed,
                headers_decoded,
                data_bytes,
                open_streams: streams.len() as u32,
                conn_window,
                digest: h,
                exn_code: -0x7000_0003,
            };
        }

        frames_parsed += 1;
        h = h.wrapping_mul(1099511628211) ^ ((ftype as u64) << 32) ^ (sid as u64);

        match ftype {
            // DATA
            0x0 => {
                let pad_len = if (flags & 0x08) != 0 { payload[0] as usize + 1 } else { 0 };
                let app_data = &payload[if (flags & 0x08) != 0 { 1 } else { 0 }..len - (if (flags & 0x08) != 0 { payload[0] as usize } else { 0 })];
                let _ = pad_len;
                data_bytes += app_data.len() as u32;
                h = h.wrapping_mul(1099511628211) ^ xxh64(app_data, sid as u64);
                conn_window -= len as i64;
                if (flags & 0x01) != 0 {
                    if let Some(st) = streams.iter_mut().find(|s| s.0 == sid) {
                        st.1 = StreamState::HalfClosedRemote;
                    }
                }
            }
            // HEADERS
            0x1 => {
                let mut off = 0usize;
                let mut pad_tail = 0usize;
                if (flags & 0x08) != 0 {
                    pad_tail = payload[0] as usize;
                    off += 1;
                }
                if (flags & 0x20) != 0 {
                    off += 5;
                }
                let frag = &payload[off..len - pad_tail];
                if !streams.iter().any(|s| s.0 == sid) {
                    streams.push((sid, StreamState::Open, 65535));
                }
                pending_header_buf.clear();
                pending_header_buf.extend_from_slice(frag);
                if (flags & 0x04) != 0 {
                    // END_HEADERS
                    match hpack.decode_block(&pending_header_buf) {
                        Ok(hdrs) => {
                            headers_decoded += hdrs.len() as u32;
                            for (k, v) in hdrs {
                                h = h.wrapping_mul(1099511628211) ^ xxh64(&k, 1) ^ xxh64(&v, 2);
                            }
                        }
                        Err(ex) => {
                            return H2SessionResult {
                                frames_parsed,
                                headers_decoded,
                                data_bytes,
                                open_streams: streams.len() as u32,
                                conn_window,
                                digest: h,
                                exn_code: ex,
                            };
                        }
                    }
                    if (flags & 0x01) != 0 {
                        if let Some(st) = streams.iter_mut().find(|s| s.0 == sid) {
                            st.1 = StreamState::HalfClosedRemote;
                        }
                    }
                } else {
                    pending_header_stream = Some(sid);
                }
            }
            // SETTINGS
            0x4 => {
                let mut cur = payload;
                while cur.remaining() >= 6 {
                    let id = cur.get_u16();
                    let val = cur.get_u32();
                    let chk = unsafe { h2_check_setting_exn(id as i32, val as i32, conn_window as i32) };
                    if chk < 0 {
                        return H2SessionResult {
                            frames_parsed,
                            headers_decoded,
                            data_bytes,
                            open_streams: streams.len() as u32,
                            conn_window,
                            digest: h,
                            exn_code: chk,
                        };
                    }
                    if id == 1 {
                        hpack.update_max_size(val as usize);
                    } else if id == 5 {
                        max_frame_size = val as i32;
                    }
                    h = h.wrapping_mul(1099511628211) ^ ((id as u64) << 32) ^ (val as u64);
                }
            }
            // PING
            0x6 => {
                h = h.wrapping_mul(1099511628211) ^ xxh64(payload, 0x66);
            }
            // RST_STREAM
            0x3 => {
                if let Some(st) = streams.iter_mut().find(|s| s.0 == sid) {
                    st.1 = StreamState::Closed;
                }
            }
            // WINDOW_UPDATE
            0x8 => {
                let mut cur = payload;
                let inc = (cur.get_u32() & 0x7FFF_FFFF) as i64;
                conn_window += inc;
                let chk = unsafe { h2_check_setting_exn(0, 0, conn_window as i32) };
                if chk < 0 {
                    return H2SessionResult {
                        frames_parsed,
                        headers_decoded,
                        data_bytes,
                        open_streams: streams.len() as u32,
                        conn_window,
                        digest: h,
                        exn_code: chk,
                    };
                }
            }
            // CONTINUATION
            0x9 => {
                pending_header_buf.extend_from_slice(payload);
                if (flags & 0x04) != 0 {
                    pending_header_stream = None;
                    match hpack.decode_block(&pending_header_buf) {
                        Ok(hdrs) => {
                            headers_decoded += hdrs.len() as u32;
                            for (k, v) in hdrs {
                                h = h.wrapping_mul(1099511628211) ^ xxh64(&k, 3) ^ xxh64(&v, 4);
                            }
                        }
                        Err(ex) => {
                            return H2SessionResult {
                                frames_parsed,
                                headers_decoded,
                                data_bytes,
                                open_streams: streams.len() as u32,
                                conn_window,
                                digest: h,
                                exn_code: ex,
                            };
                        }
                    }
                }
            }
            _ => {
                h = h.wrapping_mul(1099511628211) ^ xxh64(payload, ftype as u64);
            }
        }

        pos += 9 + len;
    }

    H2SessionResult {
        frames_parsed,
        headers_decoded,
        data_bytes,
        open_streams: streams.len() as u32,
        conn_window,
        digest: h,
        exn_code: 0,
    }
}
