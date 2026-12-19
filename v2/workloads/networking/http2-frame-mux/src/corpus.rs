use crate::frame::{
    encode_ping, encode_settings_frame, encode_window_update, flags, FrameHeader, FrameType,
    SettingPair, H2_PREFACE,
};
use crate::hpack::{encode_prefixed_int, encode_str_raw};
use bytes::{BufMut, BytesMut};
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};

pub fn build_h2_session(seed: u64, num_streams: u32) -> Vec<u8> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut buf = BytesMut::with_capacity(64 * 1024);
    buf.put_slice(H2_PREFACE);

    // Client initial SETTINGS
    encode_settings_frame(
        &mut buf,
        false,
        &[
            SettingPair { id: 1, value: 8192 },
            SettingPair { id: 3, value: 64 },
            SettingPair { id: 4, value: 131_072 },
            SettingPair { id: 5, value: 16_384 },
        ],
    );
    encode_window_update(&mut buf, 0, 65_536);

    let mut hblock = Vec::with_capacity(256);
    let mut payload = vec![0u8; 1024];

    for idx in 0..num_streams {
        let stream_id = 1 + idx * 2;
        hblock.clear();
        // Indexed :method GET/POST, :scheme https, :path /
        hblock.push(0x80 | if idx % 3 == 0 { 3 } else { 2 });
        hblock.push(0x80 | 7);
        hblock.push(0x80 | 4);
        // Literal with incremental indexing for :authority and custom headers
        encode_prefixed_int(&mut hblock, 6, 0x40, 1);
        encode_str_raw(&mut hblock, b"api.glorp.internal");

        encode_prefixed_int(&mut hblock, 6, 0x40, 0);
        encode_str_raw(&mut hblock, b"x-request-seq");
        let seq_str = format!("req-{}-{}", seed & 0xFF, stream_id);
        encode_str_raw(&mut hblock, seq_str.as_bytes());

        encode_prefixed_int(&mut hblock, 4, 0x00, 58); // user-agent
        encode_str_raw(&mut hblock, b"glorp-h2-client/2.0");

        let has_body = (idx % 3) == 0;
        let split_cont = (idx % 5) == 4 && hblock.len() > 24;

        if split_cont {
            let split_at = hblock.len() / 2;
            let hdr1 = FrameHeader {
                length: (split_at + 5) as u32,
                frame_type_raw: FrameType::Headers as u8,
                frame_type: Some(FrameType::Headers),
                flags: flags::PRIORITY | if !has_body { flags::END_STREAM } else { 0 },
                stream_id,
            };
            hdr1.encode(&mut buf);
            buf.put_u32(if stream_id > 3 { stream_id - 2 } else { 0 });
            buf.put_u8(32);
            buf.put_slice(&hblock[..split_at]);

            let hdr2 = FrameHeader {
                length: (hblock.len() - split_at) as u32,
                frame_type_raw: FrameType::Continuation as u8,
                frame_type: Some(FrameType::Continuation),
                flags: flags::END_HEADERS,
                stream_id,
            };
            hdr2.encode(&mut buf);
            buf.put_slice(&hblock[split_at..]);
        } else {
            let hdr = FrameHeader {
                length: hblock.len() as u32,
                frame_type_raw: FrameType::Headers as u8,
                frame_type: Some(FrameType::Headers),
                flags: flags::END_HEADERS | if !has_body { flags::END_STREAM } else { 0 },
                stream_id,
            };
            hdr.encode(&mut buf);
            buf.put_slice(&hblock);
        }

        if has_body {
            let chunks = 1 + (rng.next_u32() % 3);
            for c in 0..chunks {
                let dlen = 128 + ((rng.next_u32() as usize) % 640);
                rng.fill_bytes(&mut payload[..dlen]);
                let is_last = c + 1 == chunks;
                let padded = (c % 2) == 1;
                let pad_len = if padded { 4u8 } else { 0u8 };
                let dhdr = FrameHeader {
                    length: (dlen + if padded { 1 + pad_len as usize } else { 0 }) as u32,
                    frame_type_raw: FrameType::Data as u8,
                    frame_type: Some(FrameType::Data),
                    flags: (if is_last { flags::END_STREAM } else { 0 })
                        | (if padded { flags::PADDED } else { 0 }),
                    stream_id,
                };
                dhdr.encode(&mut buf);
                if padded {
                    buf.put_u8(pad_len);
                }
                buf.put_slice(&payload[..dlen]);
                if padded {
                    buf.put_bytes(0, pad_len as usize);
                }
            }
        }

        if idx % 7 == 3 {
            let mut opaque = [0u8; 8];
            rng.fill_bytes(&mut opaque);
            encode_ping(&mut buf, false, opaque);
        }
        if idx % 11 == 5 {
            let rst = FrameHeader {
                length: 4,
                frame_type_raw: FrameType::RstStream as u8,
                frame_type: Some(FrameType::RstStream),
                flags: 0,
                stream_id,
            };
            rst.encode(&mut buf);
            buf.put_u32(0x8); // CANCEL
        }
        if idx % 9 == 4 {
            encode_window_update(&mut buf, stream_id, 32_768);
        }
    }

    // Graceful GOAWAY
    let go = FrameHeader {
        length: 12,
        frame_type_raw: FrameType::GoAway as u8,
        frame_type: Some(FrameType::GoAway),
        flags: 0,
        stream_id: 0,
    };
    go.encode(&mut buf);
    buf.put_u32(1 + (num_streams.saturating_sub(1)) * 2);
    buf.put_u32(0);
    buf.put_slice(b"done");

    buf.to_vec()
}
