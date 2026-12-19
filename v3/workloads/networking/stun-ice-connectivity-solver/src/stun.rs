use crc32fast::Hasher as Crc32;
use hmac::{Hmac, Mac};
use sha1::Sha1;

type HmacSha1 = Hmac<Sha1>;

pub const STUN_MAGIC_COOKIE: u32 = 0x2112_A442;
pub const STUN_FINGERPRINT_XOR: u32 = 0x5354_554E;

pub const MSG_BINDING_REQ: u16 = 0x0001;
pub const MSG_BINDING_RESP: u16 = 0x0101;
pub const MSG_BINDING_ERR: u16 = 0x0111;

pub const ATTR_USERNAME: u16 = 0x0006;
pub const ATTR_MESSAGE_INTEGRITY: u16 = 0x0008;
pub const ATTR_ERROR_CODE: u16 = 0x0009;
pub const ATTR_XOR_MAPPED_ADDR: u16 = 0x0020;
pub const ATTR_PRIORITY: u16 = 0x0024;
pub const ATTR_USE_CANDIDATE: u16 = 0x0025;
pub const ATTR_FINGERPRINT: u16 = 0x8028;
pub const ATTR_ICE_CONTROLLED: u16 = 0x8029;
pub const ATTR_ICE_CONTROLLING: u16 = 0x802A;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum IpAddr {
    V4([u8; 4]),
    V6([u8; 16]),
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct SockAddr {
    pub ip: IpAddr,
    pub port: u16,
}

#[derive(Clone, Debug)]
pub struct StunMessage {
    pub msg_type: u16,
    pub tx_id: [u8; 12],
    pub username: Vec<u8>,
    pub priority: Option<u32>,
    pub use_candidate: bool,
    pub ice_controlling: Option<u64>,
    pub ice_controlled: Option<u64>,
    pub xor_mapped: Option<SockAddr>,
    pub error_code: Option<u16>,
}

fn push_attr(buf: &mut Vec<u8>, attr_type: u16, val: &[u8]) {
    buf.extend_from_slice(&attr_type.to_be_bytes());
    buf.extend_from_slice(&(val.len() as u16).to_be_bytes());
    buf.extend_from_slice(val);
    let pad = (4 - (val.len() & 3)) & 3;
    for _ in 0..pad {
        buf.push(0);
    }
}

fn xor_addr_bytes(addr: SockAddr, tx_id: &[u8; 12]) -> Vec<u8> {
    let mut out = Vec::with_capacity(20);
    out.push(0);
    let xport = addr.port ^ ((STUN_MAGIC_COOKIE >> 16) as u16);
    match addr.ip {
        IpAddr::V4(ip4) => {
            out.push(0x01);
            out.extend_from_slice(&xport.to_be_bytes());
            let cookie = STUN_MAGIC_COOKIE.to_be_bytes();
            for i in 0..4 {
                out.push(ip4[i] ^ cookie[i]);
            }
        }
        IpAddr::V6(ip6) => {
            out.push(0x02);
            out.extend_from_slice(&xport.to_be_bytes());
            let cookie = STUN_MAGIC_COOKIE.to_be_bytes();
            for i in 0..4 {
                out.push(ip6[i] ^ cookie[i]);
            }
            for i in 0..12 {
                out.push(ip6[4 + i] ^ tx_id[i]);
            }
        }
    }
    out
}

fn unxor_addr_bytes(val: &[u8], tx_id: &[u8; 12]) -> Option<SockAddr> {
    if val.len() < 4 {
        return None;
    }
    let family = val[1];
    let xport = u16::from_be_bytes([val[2], val[3]]);
    let port = xport ^ ((STUN_MAGIC_COOKIE >> 16) as u16);
    let cookie = STUN_MAGIC_COOKIE.to_be_bytes();
    if family == 0x01 && val.len() >= 8 {
        let mut ip4 = [0u8; 4];
        for i in 0..4 {
            ip4[i] = val[4 + i] ^ cookie[i];
        }
        Some(SockAddr {
            ip: IpAddr::V4(ip4),
            port,
        })
    } else if family == 0x02 && val.len() >= 20 {
        let mut ip6 = [0u8; 16];
        for i in 0..4 {
            ip6[i] = val[4 + i] ^ cookie[i];
        }
        for i in 0..12 {
            ip6[4 + i] = val[8 + i] ^ tx_id[i];
        }
        Some(SockAddr {
            ip: IpAddr::V6(ip6),
            port,
        })
    } else {
        None
    }
}

pub fn encode_stun(msg: &StunMessage, key: &[u8]) -> Vec<u8> {
    let mut buf = Vec::with_capacity(128);
    buf.extend_from_slice(&msg.msg_type.to_be_bytes());
    buf.extend_from_slice(&0u16.to_be_bytes()); // length placeholder
    buf.extend_from_slice(&STUN_MAGIC_COOKIE.to_be_bytes());
    buf.extend_from_slice(&msg.tx_id);

    if !msg.username.is_empty() {
        push_attr(&mut buf, ATTR_USERNAME, &msg.username);
    }
    if let Some(p) = msg.priority {
        push_attr(&mut buf, ATTR_PRIORITY, &p.to_be_bytes());
    }
    if msg.use_candidate {
        push_attr(&mut buf, ATTR_USE_CANDIDATE, &[]);
    }
    if let Some(tb) = msg.ice_controlling {
        push_attr(&mut buf, ATTR_ICE_CONTROLLING, &tb.to_be_bytes());
    }
    if let Some(tb) = msg.ice_controlled {
        push_attr(&mut buf, ATTR_ICE_CONTROLLED, &tb.to_be_bytes());
    }
    if let Some(addr) = msg.xor_mapped {
        let xb = xor_addr_bytes(addr, &msg.tx_id);
        push_attr(&mut buf, ATTR_XOR_MAPPED_ADDR, &xb);
    }
    if let Some(code) = msg.error_code {
        let class = ((code / 100) as u8) & 0x07;
        let num = (code % 100) as u8;
        let err_val = [0u8, 0u8, class, num, b'r', b'o', b'l', b'e'];
        push_attr(&mut buf, ATTR_ERROR_CODE, &err_val);
    }

    // RFC 8489: length includes MESSAGE-INTEGRITY (24 bytes) before computing HMAC-SHA1
    let len_for_mi = (buf.len() - 20 + 24) as u16;
    buf[2..4].copy_from_slice(&len_for_mi.to_be_bytes());

    let mut mac = HmacSha1::new_from_slice(key).expect("hmac key");
    mac.update(&buf);
    let tag = mac.finalize().into_bytes();
    push_attr(&mut buf, ATTR_MESSAGE_INTEGRITY, &tag);

    // FINGERPRINT (8 bytes)
    let len_for_fp = (buf.len() - 20 + 8) as u16;
    buf[2..4].copy_from_slice(&len_for_fp.to_be_bytes());
    let mut crc = Crc32::new();
    crc.update(&buf);
    let fp = crc.finalize() ^ STUN_FINGERPRINT_XOR;
    push_attr(&mut buf, ATTR_FINGERPRINT, &fp.to_be_bytes());

    buf
}

pub fn decode_stun(buf: &[u8], key: &[u8]) -> Result<StunMessage, u32> {
    if buf.len() < 20 {
        return Err(1);
    }
    let msg_type = u16::from_be_bytes([buf[0], buf[1]]);
    let msg_len = u16::from_be_bytes([buf[2], buf[3]]) as usize;
    let cookie = u32::from_be_bytes([buf[4], buf[5], buf[6], buf[7]]);
    if cookie != STUN_MAGIC_COOKIE || 20 + msg_len > buf.len() || (msg_len & 3) != 0 {
        return Err(2);
    }
    let mut tx_id = [0u8; 12];
    tx_id.copy_from_slice(&buf[8..20]);

    let mut msg = StunMessage {
        msg_type,
        tx_id,
        username: Vec::new(),
        priority: None,
        use_candidate: false,
        ice_controlling: None,
        ice_controlled: None,
        xor_mapped: None,
        error_code: None,
    };

    let mut mi_verified = false;
    let mut fp_verified = false;
    let mut pos = 20usize;
    let end = 20 + msg_len;

    while pos + 4 <= end {
        let atype = u16::from_be_bytes([buf[pos], buf[pos + 1]]);
        let alen = u16::from_be_bytes([buf[pos + 2], buf[pos + 3]]) as usize;
        let vstart = pos + 4;
        if vstart + alen > end {
            return Err(3);
        }
        let val = &buf[vstart..vstart + alen];

        match atype {
            ATTR_USERNAME => msg.username = val.to_vec(),
            ATTR_PRIORITY if alen == 4 => {
                msg.priority = Some(u32::from_be_bytes([val[0], val[1], val[2], val[3]]));
            }
            ATTR_USE_CANDIDATE => msg.use_candidate = true,
            ATTR_ICE_CONTROLLING if alen == 8 => {
                msg.ice_controlling = Some(u64::from_be_bytes(val.try_into().unwrap()));
            }
            ATTR_ICE_CONTROLLED if alen == 8 => {
                msg.ice_controlled = Some(u64::from_be_bytes(val.try_into().unwrap()));
            }
            ATTR_XOR_MAPPED_ADDR => {
                msg.xor_mapped = unxor_addr_bytes(val, &tx_id);
            }
            ATTR_ERROR_CODE if alen >= 4 => {
                let class = u16::from(val[2] & 0x07);
                let num = u16::from(val[3]);
                msg.error_code = Some(class * 100 + num);
            }
            ATTR_MESSAGE_INTEGRITY if alen == 20 => {
                let mi_len = (pos + 24 - 20) as u16;
                let mut hdr = [0u8; 4];
                hdr[0..2].copy_from_slice(&buf[0..2]);
                hdr[2..4].copy_from_slice(&mi_len.to_be_bytes());
                let mut mac = HmacSha1::new_from_slice(key).map_err(|_| 4u32)?;
                mac.update(&hdr);
                mac.update(&buf[4..pos]);
                if mac.verify_slice(val).is_err() {
                    return Err(5);
                }
                mi_verified = true;
            }
            ATTR_FINGERPRINT if alen == 4 => {
                let mut crc = Crc32::new();
                crc.update(&buf[0..pos]);
                let expected = crc.finalize() ^ STUN_FINGERPRINT_XOR;
                let got = u32::from_be_bytes([val[0], val[1], val[2], val[3]]);
                if expected != got {
                    return Err(6);
                }
                fp_verified = true;
            }
            _ => {}
        }

        let padded = (alen + 3) & !3;
        pos = vstart + padded;
    }

    if !mi_verified || !fp_verified {
        return Err(7);
    }
    Ok(msg)
}
