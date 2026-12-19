use crate::simd_mask::apply_ws_mask_relaxed;
use sha1::{Digest, Sha1};

pub const WS_GUID: &[u8] = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11";

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum OpCode {
    Continuation = 0x0,
    Text = 0x1,
    Binary = 0x2,
    Close = 0x8,
    Ping = 0x9,
    Pong = 0xA,
}

impl OpCode {
    fn from_u8(v: u8) -> Option<Self> {
        match v {
            0x0 => Some(OpCode::Continuation),
            0x1 => Some(OpCode::Text),
            0x2 => Some(OpCode::Binary),
            0x8 => Some(OpCode::Close),
            0x9 => Some(OpCode::Ping),
            0xA => Some(OpCode::Pong),
            _ => None,
        }
    }

    fn is_control(self) -> bool {
        (self as u8) >= 0x8
    }
}

#[derive(Clone, Debug)]
pub struct WsFrame {
    pub fin: bool,
    pub rsv1: bool,
    pub opcode: OpCode,
    pub masked: bool,
    pub mask_key: [u8; 4],
    pub payload: Vec<u8>,
}

pub fn compute_ws_accept_key(client_key_b64: &[u8]) -> [u8; 28] {
    let mut hasher = Sha1::new();
    hasher.update(client_key_b64);
    hasher.update(WS_GUID);
    let digest = hasher.finalize();

    const B64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = [b'='; 28];
    let mut oi = 0usize;
    let mut i = 0usize;
    while i < 20 {
        let b0 = digest[i];
        let b1 = if i + 1 < 20 { digest[i + 1] } else { 0 };
        let b2 = if i + 2 < 20 { digest[i + 2] } else { 0 };
        out[oi] = B64[(b0 >> 2) as usize];
        out[oi + 1] = B64[(((b0 & 0x03) << 4) | (b1 >> 4)) as usize];
        if i + 1 < 20 {
            out[oi + 2] = B64[(((b1 & 0x0F) << 2) | (b2 >> 6)) as usize];
        }
        if i + 2 < 20 {
            out[oi + 3] = B64[(b2 & 0x3F) as usize];
        }
        oi += 4;
        i += 3;
    }
    out
}

pub fn encode_ws_frame(frame: &WsFrame) -> Vec<u8> {
    let plen = frame.payload.len();
    let mut out = Vec::with_capacity(14 + plen);
    let b0 = (if frame.fin { 0x80 } else { 0 })
        | (if frame.rsv1 { 0x40 } else { 0 })
        | (frame.opcode as u8);
    out.push(b0);

    let mask_bit = if frame.masked { 0x80u8 } else { 0u8 };
    if plen <= 125 {
        out.push(mask_bit | (plen as u8));
    } else if plen <= 65535 {
        out.push(mask_bit | 126);
        out.extend_from_slice(&(plen as u16).to_be_bytes());
    } else {
        out.push(mask_bit | 127);
        out.extend_from_slice(&(plen as u64).to_be_bytes());
    }

    if frame.masked {
        out.extend_from_slice(&frame.mask_key);
    }
    let start = out.len();
    out.extend_from_slice(&frame.payload);
    if frame.masked {
        apply_ws_mask_relaxed(&mut out[start..], frame.mask_key, 0);
    }
    out
}

pub fn decode_ws_frame(buf: &[u8]) -> Result<(WsFrame, usize), u32> {
    if buf.len() < 2 {
        return Err(1);
    }
    let b0 = buf[0];
    let b1 = buf[1];
    let fin = (b0 & 0x80) != 0;
    let rsv1 = (b0 & 0x40) != 0;
    if (b0 & 0x30) != 0 {
        return Err(2); // RSV2/RSV3 must be 0
    }
    let opcode = OpCode::from_u8(b0 & 0x0F).ok_or(3u32)?;
    if opcode.is_control() && (!fin || rsv1) {
        return Err(4);
    }

    let masked = (b1 & 0x80) != 0;
    let mut pos = 2usize;
    let plen = match b1 & 0x7F {
        126 => {
            if pos + 2 > buf.len() {
                return Err(5);
            }
            let n = u16::from_be_bytes([buf[pos], buf[pos + 1]]) as usize;
            pos += 2;
            n
        }
        127 => {
            if pos + 8 > buf.len() {
                return Err(5);
            }
            let n = u64::from_be_bytes(buf[pos..pos + 8].try_into().unwrap()) as usize;
            pos += 8;
            n
        }
        n => n as usize,
    };

    if opcode.is_control() && plen > 125 {
        return Err(6);
    }

    let mut mask_key = [0u8; 4];
    if masked {
        if pos + 4 > buf.len() {
            return Err(7);
        }
        mask_key.copy_from_slice(&buf[pos..pos + 4]);
        pos += 4;
    }

    if pos + plen > buf.len() {
        return Err(8);
    }
    let mut payload = buf[pos..pos + plen].to_vec();
    if masked {
        apply_ws_mask_relaxed(&mut payload, mask_key, 0);
    }
    Ok((
        WsFrame {
            fin,
            rsv1,
            opcode,
            masked,
            mask_key,
            payload,
        },
        pos + plen,
    ))
}
