use bytes::{Buf, BufMut, BytesMut};

pub const H2_PREFACE: &[u8; 24] = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n";
pub const FRAME_HEADER_LEN: usize = 9;
pub const DEFAULT_INITIAL_WINDOW: i32 = 65_535;
pub const DEFAULT_MAX_FRAME_SIZE: u32 = 16_384;
pub const MAX_ALLOWED_FRAME_SIZE: u32 = 16_777_215;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum FrameType {
    Data = 0x0,
    Headers = 0x1,
    Priority = 0x2,
    RstStream = 0x3,
    Settings = 0x4,
    PushPromise = 0x5,
    Ping = 0x6,
    GoAway = 0x7,
    WindowUpdate = 0x8,
    Continuation = 0x9,
}

impl FrameType {
    pub fn from_u8(v: u8) -> Option<Self> {
        match v {
            0x0 => Some(Self::Data),
            0x1 => Some(Self::Headers),
            0x2 => Some(Self::Priority),
            0x3 => Some(Self::RstStream),
            0x4 => Some(Self::Settings),
            0x5 => Some(Self::PushPromise),
            0x6 => Some(Self::Ping),
            0x7 => Some(Self::GoAway),
            0x8 => Some(Self::WindowUpdate),
            0x9 => Some(Self::Continuation),
            _ => None,
        }
    }
}

pub mod flags {
    pub const ACK: u8 = 0x01;
    pub const END_STREAM: u8 = 0x01;
    pub const END_HEADERS: u8 = 0x04;
    pub const PADDED: u8 = 0x08;
    pub const PRIORITY: u8 = 0x20;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum ErrorCode {
    NoError = 0x0,
    ProtocolError = 0x1,
    InternalError = 0x2,
    FlowControlError = 0x3,
    SettingsTimeout = 0x4,
    StreamClosed = 0x5,
    FrameSizeError = 0x6,
    RefusedStream = 0x7,
    Cancel = 0x8,
    CompressionError = 0x9,
}

#[derive(Clone, Copy, Debug)]
pub struct FrameHeader {
    pub length: u32,
    pub frame_type_raw: u8,
    pub frame_type: Option<FrameType>,
    pub flags: u8,
    pub stream_id: u32,
}

impl FrameHeader {
    pub fn decode(buf: &mut &[u8]) -> Result<Self, ErrorCode> {
        if buf.len() < FRAME_HEADER_LEN {
            return Err(ErrorCode::FrameSizeError);
        }
        let b0 = buf.get_u8() as u32;
        let b1 = buf.get_u8() as u32;
        let b2 = buf.get_u8() as u32;
        let length = (b0 << 16) | (b1 << 8) | b2;
        let frame_type_raw = buf.get_u8();
        let flags = buf.get_u8();
        let stream_id = buf.get_u32() & 0x7FFF_FFFF;
        Ok(Self {
            length,
            frame_type_raw,
            frame_type: FrameType::from_u8(frame_type_raw),
            flags,
            stream_id,
        })
    }

    pub fn encode(&self, dst: &mut BytesMut) {
        dst.put_u8(((self.length >> 16) & 0xFF) as u8);
        dst.put_u8(((self.length >> 8) & 0xFF) as u8);
        dst.put_u8((self.length & 0xFF) as u8);
        dst.put_u8(self.frame_type_raw);
        dst.put_u8(self.flags);
        dst.put_u32(self.stream_id & 0x7FFF_FFFF);
    }
}

#[derive(Clone, Copy, Debug)]
pub struct SettingPair {
    pub id: u16,
    pub value: u32,
}

#[derive(Clone, Debug)]
pub enum DecodedFrame<'a> {
    Data {
        stream_id: u32,
        end_stream: bool,
        padded_len: u8,
        payload: &'a [u8],
    },
    Headers {
        stream_id: u32,
        end_stream: bool,
        end_headers: bool,
        priority: Option<(bool, u32, u8)>,
        header_block: &'a [u8],
    },
    Priority {
        stream_id: u32,
        exclusive: bool,
        dependency: u32,
        weight: u8,
    },
    RstStream {
        stream_id: u32,
        error_code: u32,
    },
    Settings {
        ack: bool,
        raw_pairs: &'a [u8],
    },
    Ping {
        ack: bool,
        opaque: [u8; 8],
    },
    GoAway {
        last_stream_id: u32,
        error_code: u32,
        debug_data: &'a [u8],
    },
    WindowUpdate {
        stream_id: u32,
        increment: u32,
    },
    Continuation {
        stream_id: u32,
        end_headers: bool,
        header_block: &'a [u8],
    },
    Unknown {
        stream_id: u32,
        raw_type: u8,
        payload: &'a [u8],
    },
}

pub fn decode_frame<'a>(
    cursor: &mut &'a [u8],
    max_frame_size: u32,
) -> Result<DecodedFrame<'a>, ErrorCode> {
    let hdr = FrameHeader::decode(cursor)?;
    if hdr.length > max_frame_size {
        return Err(ErrorCode::FrameSizeError);
    }
    let len = hdr.length as usize;
    if cursor.len() < len {
        return Err(ErrorCode::FrameSizeError);
    }
    let (mut payload, rest) = cursor.split_at(len);
    *cursor = rest;

    match hdr.frame_type {
        Some(FrameType::Data) => {
            if hdr.stream_id == 0 {
                return Err(ErrorCode::ProtocolError);
            }
            let mut pad_len = 0u8;
            if (hdr.flags & flags::PADDED) != 0 {
                if payload.is_empty() {
                    return Err(ErrorCode::ProtocolError);
                }
                pad_len = payload[0];
                payload = &payload[1..];
                if (pad_len as usize) > payload.len() {
                    return Err(ErrorCode::ProtocolError);
                }
                payload = &payload[..payload.len() - (pad_len as usize)];
            }
            Ok(DecodedFrame::Data {
                stream_id: hdr.stream_id,
                end_stream: (hdr.flags & flags::END_STREAM) != 0,
                padded_len: pad_len,
                payload,
            })
        }
        Some(FrameType::Headers) => {
            if hdr.stream_id == 0 {
                return Err(ErrorCode::ProtocolError);
            }
            if (hdr.flags & flags::PADDED) != 0 {
                if payload.is_empty() {
                    return Err(ErrorCode::ProtocolError);
                }
                let pad_len = payload[0] as usize;
                payload = &payload[1..];
                if pad_len > payload.len() {
                    return Err(ErrorCode::ProtocolError);
                }
                payload = &payload[..payload.len() - pad_len];
            }
            let mut priority = None;
            if (hdr.flags & flags::PRIORITY) != 0 {
                if payload.len() < 5 {
                    return Err(ErrorCode::FrameSizeError);
                }
                let dep_raw = u32::from_be_bytes([payload[0], payload[1], payload[2], payload[3]]);
                let exclusive = (dep_raw & 0x8000_0000) != 0;
                let dep = dep_raw & 0x7FFF_FFFF;
                let weight = payload[4];
                if dep == hdr.stream_id {
                    return Err(ErrorCode::ProtocolError);
                }
                priority = Some((exclusive, dep, weight));
                payload = &payload[5..];
            }
            Ok(DecodedFrame::Headers {
                stream_id: hdr.stream_id,
                end_stream: (hdr.flags & flags::END_STREAM) != 0,
                end_headers: (hdr.flags & flags::END_HEADERS) != 0,
                priority,
                header_block: payload,
            })
        }
        Some(FrameType::Priority) => {
            if hdr.stream_id == 0 {
                return Err(ErrorCode::ProtocolError);
            }
            if payload.len() != 5 {
                return Err(ErrorCode::FrameSizeError);
            }
            let dep_raw = u32::from_be_bytes([payload[0], payload[1], payload[2], payload[3]]);
            let exclusive = (dep_raw & 0x8000_0000) != 0;
            let dep = dep_raw & 0x7FFF_FFFF;
            if dep == hdr.stream_id {
                return Err(ErrorCode::ProtocolError);
            }
            Ok(DecodedFrame::Priority {
                stream_id: hdr.stream_id,
                exclusive,
                dependency: dep,
                weight: payload[4],
            })
        }
        Some(FrameType::RstStream) => {
            if hdr.stream_id == 0 {
                return Err(ErrorCode::ProtocolError);
            }
            if payload.len() != 4 {
                return Err(ErrorCode::FrameSizeError);
            }
            let err = u32::from_be_bytes([payload[0], payload[1], payload[2], payload[3]]);
            Ok(DecodedFrame::RstStream {
                stream_id: hdr.stream_id,
                error_code: err,
            })
        }
        Some(FrameType::Settings) => {
            if hdr.stream_id != 0 {
                return Err(ErrorCode::ProtocolError);
            }
            let ack = (hdr.flags & flags::ACK) != 0;
            if ack && !payload.is_empty() {
                return Err(ErrorCode::FrameSizeError);
            }
            if !ack && (payload.len() % 6) != 0 {
                return Err(ErrorCode::FrameSizeError);
            }
            Ok(DecodedFrame::Settings {
                ack,
                raw_pairs: payload,
            })
        }
        Some(FrameType::Ping) => {
            if hdr.stream_id != 0 {
                return Err(ErrorCode::ProtocolError);
            }
            if payload.len() != 8 {
                return Err(ErrorCode::FrameSizeError);
            }
            let mut opaque = [0u8; 8];
            opaque.copy_from_slice(payload);
            Ok(DecodedFrame::Ping {
                ack: (hdr.flags & flags::ACK) != 0,
                opaque,
            })
        }
        Some(FrameType::GoAway) => {
            if hdr.stream_id != 0 {
                return Err(ErrorCode::ProtocolError);
            }
            if payload.len() < 8 {
                return Err(ErrorCode::FrameSizeError);
            }
            let last_stream_id =
                u32::from_be_bytes([payload[0], payload[1], payload[2], payload[3]]) & 0x7FFF_FFFF;
            let error_code = u32::from_be_bytes([payload[4], payload[5], payload[6], payload[7]]);
            Ok(DecodedFrame::GoAway {
                last_stream_id,
                error_code,
                debug_data: &payload[8..],
            })
        }
        Some(FrameType::WindowUpdate) => {
            if payload.len() != 4 {
                return Err(ErrorCode::FrameSizeError);
            }
            let inc =
                u32::from_be_bytes([payload[0], payload[1], payload[2], payload[3]]) & 0x7FFF_FFFF;
            if inc == 0 {
                return Err(ErrorCode::ProtocolError);
            }
            Ok(DecodedFrame::WindowUpdate {
                stream_id: hdr.stream_id,
                increment: inc,
            })
        }
        Some(FrameType::Continuation) => {
            if hdr.stream_id == 0 {
                return Err(ErrorCode::ProtocolError);
            }
            Ok(DecodedFrame::Continuation {
                stream_id: hdr.stream_id,
                end_headers: (hdr.flags & flags::END_HEADERS) != 0,
                header_block: payload,
            })
        }
        _ => Ok(DecodedFrame::Unknown {
            stream_id: hdr.stream_id,
            raw_type: hdr.frame_type_raw,
            payload,
        }),
    }
}

pub fn encode_settings_frame(dst: &mut BytesMut, ack: bool, pairs: &[SettingPair]) {
    let hdr = FrameHeader {
        length: if ack { 0 } else { (pairs.len() * 6) as u32 },
        frame_type_raw: FrameType::Settings as u8,
        frame_type: Some(FrameType::Settings),
        flags: if ack { flags::ACK } else { 0 },
        stream_id: 0,
    };
    hdr.encode(dst);
    if !ack {
        for p in pairs {
            dst.put_u16(p.id);
            dst.put_u32(p.value);
        }
    }
}

pub fn encode_window_update(dst: &mut BytesMut, stream_id: u32, increment: u32) {
    let hdr = FrameHeader {
        length: 4,
        frame_type_raw: FrameType::WindowUpdate as u8,
        frame_type: Some(FrameType::WindowUpdate),
        flags: 0,
        stream_id,
    };
    hdr.encode(dst);
    dst.put_u32(increment & 0x7FFF_FFFF);
}

pub fn encode_ping(dst: &mut BytesMut, ack: bool, opaque: [u8; 8]) {
    let hdr = FrameHeader {
        length: 8,
        frame_type_raw: FrameType::Ping as u8,
        frame_type: Some(FrameType::Ping),
        flags: if ack { flags::ACK } else { 0 },
        stream_id: 0,
    };
    hdr.encode(dst);
    dst.put_slice(&opaque);
}
