use alloc::vec::Vec;
use crate::utf8::Utf8Validator;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum Opcode {
    Continuation = 0x0,
    Text = 0x1,
    Binary = 0x2,
    Close = 0x8,
    Ping = 0x9,
    Pong = 0xA,
}

impl Opcode {
    fn from_u8(v: u8) -> Option<Self> {
        match v {
            0x0 => Some(Self::Continuation),
            0x1 => Some(Self::Text),
            0x2 => Some(Self::Binary),
            0x8 => Some(Self::Close),
            0x9 => Some(Self::Ping),
            0xA => Some(Self::Pong),
            _ => None,
        }
    }

    #[inline]
    pub fn is_control(self) -> bool {
        (self as u8) >= 0x8
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum DecodeError {
    NonZeroRsv,
    InvalidOpcode,
    FragmentedControl,
    ControlTooLarge,
    NonMinimalLength,
    UnexpectedContinuation,
    ExpectedContinuation,
    InvalidUtf8,
    InvalidClosePayload,
    InvalidCloseCode,
    PayloadTooLarge,
}

#[derive(Clone, Copy, Debug)]
pub struct FrameHeader {
    pub fin: bool,
    pub opcode: Opcode,
    pub masked: bool,
    pub mask_key: [u8; 4],
    pub payload_len: u64,
}

#[derive(Clone, Debug)]
pub enum WsEvent {
    Text(Vec<u8>),
    Binary(Vec<u8>),
    Ping(Vec<u8>),
    Pong(Vec<u8>),
    Close { code: Option<u16>, reason: Vec<u8> },
}

/// 32-bit XOR unmasking ring tracking mask rotation across arbitrary chunk boundaries.
#[derive(Clone, Copy, Debug)]
pub struct MaskRing {
    key: [u8; 4],
    phase: usize,
}

impl MaskRing {
    pub fn new(key: [u8; 4]) -> Self {
        Self { key, phase: 0 }
    }

    #[inline]
    pub fn unmask_in_place(&mut self, data: &mut [u8]) {
        if data.is_empty() {
            return;
        }
        let mut i = 0;
        let len = data.len();

        // Align phase to 0 before 4-byte word XOR loop
        while i < len && self.phase != 0 {
            data[i] ^= self.key[self.phase];
            self.phase = (self.phase + 1) & 3;
            i += 1;
        }

        let word_key = u32::from_ne_bytes(self.key);
        while i + 4 <= len {
            let chunk = u32::from_ne_bytes([data[i], data[i + 1], data[i + 2], data[i + 3]]);
            let out = (chunk ^ word_key).to_ne_bytes();
            data[i] = out[0];
            data[i + 1] = out[1];
            data[i + 2] = out[2];
            data[i + 3] = out[3];
            i += 4;
        }

        while i < len {
            data[i] ^= self.key[self.phase];
            self.phase = (self.phase + 1) & 3;
            i += 1;
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum ParseState {
    Hdr0,
    Hdr1,
    ExtLen16,
    ExtLen64,
    MaskKey,
    Payload,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum FragKind {
    None,
    Text,
    Binary,
}

pub struct WsDecoder {
    state: ParseState,
    b0: u8,
    b1: u8,
    ext_buf: [u8; 8],
    ext_pos: usize,
    mask_buf: [u8; 4],
    mask_pos: usize,
    cur_header: FrameHeader,
    cur_remaining: usize,
    cur_payload: Vec<u8>,
    mask_ring: MaskRing,
    frag_kind: FragKind,
    frag_buf: Vec<u8>,
    utf8: Utf8Validator,
    max_frame_bytes: usize,
    pub frames_decoded: u64,
    pub bytes_unmasked: u64,
}

impl WsDecoder {
    pub fn new(max_frame_bytes: usize) -> Self {
        Self {
            state: ParseState::Hdr0,
            b0: 0,
            b1: 0,
            ext_buf: [0; 8],
            ext_pos: 0,
            mask_buf: [0; 4],
            mask_pos: 0,
            cur_header: FrameHeader {
                fin: false,
                opcode: Opcode::Text,
                masked: false,
                mask_key: [0; 4],
                payload_len: 0,
            },
            cur_remaining: 0,
            cur_payload: Vec::new(),
            mask_ring: MaskRing::new([0; 4]),
            frag_kind: FragKind::None,
            frag_buf: Vec::new(),
            utf8: Utf8Validator::new(),
            max_frame_bytes,
            frames_decoded: 0,
            bytes_unmasked: 0,
        }
    }

    pub fn is_valid_close_code(code: u16) -> bool {
        matches!(code, 1000..=1003 | 1007..=1011 | 3000..=4999)
    }

    pub fn feed(&mut self, input: &[u8], events: &mut Vec<WsEvent>) -> Result<(), DecodeError> {
        let mut pos = 0;
        while pos < input.len() {
            match self.state {
                ParseState::Hdr0 => {
                    self.b0 = input[pos];
                    pos += 1;
                    if (self.b0 & 0x70) != 0 {
                        return Err(DecodeError::NonZeroRsv);
                    }
                    let Some(op) = Opcode::from_u8(self.b0 & 0x0F) else {
                        return Err(DecodeError::InvalidOpcode);
                    };
                    let fin = (self.b0 & 0x80) != 0;
                    if op.is_control() && !fin {
                        return Err(DecodeError::FragmentedControl);
                    }
                    if !op.is_control() {
                        match (self.frag_kind, op) {
                            (FragKind::None, Opcode::Continuation) => {
                                return Err(DecodeError::UnexpectedContinuation);
                            }
                            (FragKind::Text | FragKind::Binary, Opcode::Text | Opcode::Binary) => {
                                return Err(DecodeError::ExpectedContinuation);
                            }
                            _ => {}
                        }
                    }
                    self.cur_header.fin = fin;
                    self.cur_header.opcode = op;
                    self.state = ParseState::Hdr1;
                }
                ParseState::Hdr1 => {
                    self.b1 = input[pos];
                    pos += 1;
                    let masked = (self.b1 & 0x80) != 0;
                    let len7 = self.b1 & 0x7F;
                    if self.cur_header.opcode.is_control() && len7 > 125 {
                        return Err(DecodeError::ControlTooLarge);
                    }
                    self.cur_header.masked = masked;
                    self.ext_pos = 0;
                    self.mask_pos = 0;
                    if len7 < 126 {
                        self.cur_header.payload_len = len7 as u64;
                        self.after_length()?;
                    } else if len7 == 126 {
                        self.state = ParseState::ExtLen16;
                    } else {
                        self.state = ParseState::ExtLen64;
                    }
                }
                ParseState::ExtLen16 => {
                    let take = (2 - self.ext_pos).min(input.len() - pos);
                    self.ext_buf[self.ext_pos..self.ext_pos + take]
                        .copy_from_slice(&input[pos..pos + take]);
                    self.ext_pos += take;
                    pos += take;
                    if self.ext_pos == 2 {
                        let v = u16::from_be_bytes([self.ext_buf[0], self.ext_buf[1]]);
                        if v < 126 {
                            return Err(DecodeError::NonMinimalLength);
                        }
                        self.cur_header.payload_len = v as u64;
                        self.after_length()?;
                    }
                }
                ParseState::ExtLen64 => {
                    let take = (8 - self.ext_pos).min(input.len() - pos);
                    self.ext_buf[self.ext_pos..self.ext_pos + take]
                        .copy_from_slice(&input[pos..pos + take]);
                    self.ext_pos += take;
                    pos += take;
                    if self.ext_pos == 8 {
                        let v = u64::from_be_bytes(self.ext_buf);
                        if (v >> 63) != 0 || v < 65536 {
                            return Err(DecodeError::NonMinimalLength);
                        }
                        self.cur_header.payload_len = v;
                        self.after_length()?;
                    }
                }
                ParseState::MaskKey => {
                    let take = (4 - self.mask_pos).min(input.len() - pos);
                    self.mask_buf[self.mask_pos..self.mask_pos + take]
                        .copy_from_slice(&input[pos..pos + take]);
                    self.mask_pos += take;
                    pos += take;
                    if self.mask_pos == 4 {
                        self.cur_header.mask_key = self.mask_buf;
                        self.mask_ring = MaskRing::new(self.mask_buf);
                        self.prepare_payload(events)?;
                    }
                }
                ParseState::Payload => {
                    let take = self.cur_remaining.min(input.len() - pos);
                    let start = self.cur_payload.len();
                    self.cur_payload.extend_from_slice(&input[pos..pos + take]);
                    if self.cur_header.masked {
                        self.mask_ring.unmask_in_place(&mut self.cur_payload[start..]);
                        self.bytes_unmasked += take as u64;
                    }
                    // Stream UTF-8 validation incrementally for Text frames / continuations
                    let is_text_stream = self.cur_header.opcode == Opcode::Text
                        || (self.cur_header.opcode == Opcode::Continuation
                            && self.frag_kind == FragKind::Text);
                    if is_text_stream {
                        self.utf8
                            .feed(&self.cur_payload[start..])
                            .map_err(|_| DecodeError::InvalidUtf8)?;
                    }
                    self.cur_remaining -= take;
                    pos += take;
                    if self.cur_remaining == 0 {
                        self.finish_frame(events)?;
                    }
                }
            }
        }
        Ok(())
    }

    fn after_length(&mut self) -> Result<(), DecodeError> {
        if self.cur_header.payload_len > self.max_frame_bytes as u64 {
            return Err(DecodeError::PayloadTooLarge);
        }
        self.cur_remaining = self.cur_header.payload_len as usize;
        self.cur_payload.clear();
        if self.cur_header.masked {
            self.state = ParseState::MaskKey;
        } else {
            self.cur_header.mask_key = [0; 4];
            self.state = ParseState::Payload;
            if self.cur_remaining == 0 {
                // Note: handled in next step if input empty? Handle immediately via helper!
            }
        }
        Ok(())
    }

    fn prepare_payload(&mut self, events: &mut Vec<WsEvent>) -> Result<(), DecodeError> {
        self.cur_payload.reserve(self.cur_remaining);
        if self.cur_remaining == 0 {
            self.finish_frame(events)?;
        } else {
            self.state = ParseState::Payload;
        }
        Ok(())
    }

    pub fn flush_zero_len(&mut self, events: &mut Vec<WsEvent>) -> Result<(), DecodeError> {
        if self.state == ParseState::Payload && self.cur_remaining == 0 {
            self.finish_frame(events)?;
        }
        Ok(())
    }

    fn finish_frame(&mut self, events: &mut Vec<WsEvent>) -> Result<(), DecodeError> {
        self.frames_decoded += 1;
        let op = self.cur_header.opcode;
        let fin = self.cur_header.fin;
        let payload = core::mem::take(&mut self.cur_payload);

        match op {
            Opcode::Ping => events.push(WsEvent::Ping(payload)),
            Opcode::Pong => events.push(WsEvent::Pong(payload)),
            Opcode::Close => {
                if payload.len() == 1 {
                    return Err(DecodeError::InvalidClosePayload);
                }
                let (code, reason) = if payload.is_empty() {
                    (None, Vec::new())
                } else {
                    let c = u16::from_be_bytes([payload[0], payload[1]]);
                    if !Self::is_valid_close_code(c) {
                        return Err(DecodeError::InvalidCloseCode);
                    }
                    let mut v = Utf8Validator::new();
                    v.feed(&payload[2..]).map_err(|_| DecodeError::InvalidUtf8)?;
                    v.finish().map_err(|_| DecodeError::InvalidUtf8)?;
                    (Some(c), payload[2..].to_vec())
                };
                events.push(WsEvent::Close { code, reason });
            }
            Opcode::Text => {
                if fin {
                    self.utf8.finish().map_err(|_| DecodeError::InvalidUtf8)?;
                    self.utf8.reset();
                    events.push(WsEvent::Text(payload));
                } else {
                    self.frag_kind = FragKind::Text;
                    self.frag_buf = payload;
                }
            }
            Opcode::Binary => {
                if fin {
                    events.push(WsEvent::Binary(payload));
                } else {
                    self.frag_kind = FragKind::Binary;
                    self.frag_buf = payload;
                }
            }
            Opcode::Continuation => {
                self.frag_buf.extend_from_slice(&payload);
                if fin {
                    let full = core::mem::take(&mut self.frag_buf);
                    let kind = self.frag_kind;
                    self.frag_kind = FragKind::None;
                    if kind == FragKind::Text {
                        self.utf8.finish().map_err(|_| DecodeError::InvalidUtf8)?;
                        self.utf8.reset();
                        events.push(WsEvent::Text(full));
                    } else {
                        events.push(WsEvent::Binary(full));
                    }
                }
            }
        }

        self.state = ParseState::Hdr0;
        Ok(())
    }
}

pub fn encode_frame(
    fin: bool,
    opcode: Opcode,
    mask: Option<[u8; 4]>,
    payload: &[u8],
) -> Vec<u8> {
    let mut out = Vec::with_capacity(14 + payload.len());
    let b0 = (if fin { 0x80 } else { 0 }) | (opcode as u8);
    out.push(b0);

    let mask_bit = if mask.is_some() { 0x80 } else { 0 };
    let len = payload.len();
    if len < 126 {
        out.push(mask_bit | (len as u8));
    } else if len <= 65535 {
        out.push(mask_bit | 126);
        out.extend_from_slice(&(len as u16).to_be_bytes());
    } else {
        out.push(mask_bit | 127);
        out.extend_from_slice(&(len as u64).to_be_bytes());
    }

    if let Some(key) = mask {
        out.extend_from_slice(&key);
        let start = out.len();
        out.extend_from_slice(payload);
        let mut ring = MaskRing::new(key);
        ring.unmask_in_place(&mut out[start..]);
    } else {
        out.extend_from_slice(payload);
    }
    out
}
