use alloc::vec::Vec;
use hmac::{Hmac, Mac};
use md5::{Digest as Md5Digest, Md5};
use sha1::Sha1;

type HmacSha1 = Hmac<Sha1>;

pub const STUN_MAGIC_COOKIE: u32 = 0x2112_A442;
pub const STUN_HEADER_LEN: usize = 20;
pub const FINGERPRINT_XOR: u32 = 0x5354_554E;

// TURN / STUN Methods & Message Types (RFC 5389 & RFC 8656)
pub const MSG_ALLOCATE_REQ: u16 = 0x0003;
pub const MSG_ALLOCATE_OK: u16 = 0x0103;
pub const MSG_ALLOCATE_ERR: u16 = 0x0113;

pub const MSG_REFRESH_REQ: u16 = 0x0004;
pub const MSG_REFRESH_OK: u16 = 0x0104;
pub const MSG_REFRESH_ERR: u16 = 0x0114;

pub const MSG_CREATE_PERM_REQ: u16 = 0x0008;
pub const MSG_CREATE_PERM_OK: u16 = 0x0108;
pub const MSG_CREATE_PERM_ERR: u16 = 0x0118;

pub const MSG_CHANNEL_BIND_REQ: u16 = 0x0009;
pub const MSG_CHANNEL_BIND_OK: u16 = 0x0109;
pub const MSG_CHANNEL_BIND_ERR: u16 = 0x0119;

pub const MSG_SEND_IND: u16 = 0x0016;
pub const MSG_DATA_IND: u16 = 0x0017;

// STUN / TURN Attribute Types
#[allow(dead_code)]
pub const ATTR_MAPPED_ADDR: u16 = 0x0001;
pub const ATTR_USERNAME: u16 = 0x0006;
pub const ATTR_MESSAGE_INTEGRITY: u16 = 0x0008;
pub const ATTR_ERROR_CODE: u16 = 0x0009;
#[allow(dead_code)]
pub const ATTR_UNKNOWN_ATTRS: u16 = 0x000A;
pub const ATTR_CHANNEL_NUMBER: u16 = 0x000C;
pub const ATTR_LIFETIME: u16 = 0x000D;
pub const ATTR_XOR_PEER_ADDR: u16 = 0x0012;
pub const ATTR_DATA: u16 = 0x0013;
pub const ATTR_REALM: u16 = 0x0014;
pub const ATTR_NONCE: u16 = 0x0015;
pub const ATTR_XOR_RELAYED_ADDR: u16 = 0x0016;
pub const ATTR_EVEN_PORT: u16 = 0x0018;
pub const ATTR_REQUESTED_TRANSPORT: u16 = 0x0019;
pub const ATTR_DONT_FRAGMENT: u16 = 0x001A;
pub const ATTR_XOR_MAPPED_ADDR: u16 = 0x0020;
pub const ATTR_RESERVATION_TOKEN: u16 = 0x0022;
pub const ATTR_FINGERPRINT: u16 = 0x8028;

pub const PROTO_UDP: u8 = 17;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum IpAddr {
    V4([u8; 4]),
    V6([u8; 16]),
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct SocketAddr {
    pub ip: IpAddr,
    pub port: u16,
}

impl SocketAddr {
    pub const fn v4(a: u8, b: u8, c: u8, d: u8, port: u16) -> Self {
        Self {
            ip: IpAddr::V4([a, b, c, d]),
            port,
        }
    }

    pub const fn v6(bytes: [u8; 16], port: u16) -> Self {
        Self {
            ip: IpAddr::V6(bytes),
            port,
        }
    }
}

#[derive(Clone, Debug)]
pub enum StunAttr {
    XorMappedAddr(SocketAddr),
    XorRelayedAddr(SocketAddr),
    XorPeerAddr(SocketAddr),
    Username(Vec<u8>),
    Realm(Vec<u8>),
    Nonce(Vec<u8>),
    Lifetime(u32),
    ChannelNumber(u16),
    RequestedTransport(u8),
    EvenPort(bool),
    ReservationToken([u8; 8]),
    DontFragment,
    Data(Vec<u8>),
    ErrorCode { code: u16, reason: Vec<u8> },
    MessageIntegrity(#[allow(dead_code)] [u8; 20]),
    Fingerprint(#[allow(dead_code)] u32),
    Unknown(u16, Vec<u8>),
}

#[derive(Clone, Debug)]
pub struct StunMessage {
    pub msg_type: u16,
    pub txn_id: [u8; 12],
    pub attrs: Vec<StunAttr>,
    pub integrity_valid: Option<bool>,
    pub fingerprint_valid: Option<bool>,
}

pub fn compute_long_term_key(username: &[u8], realm: &[u8], password: &[u8]) -> [u8; 16] {
    let mut hasher = Md5::new();
    hasher.update(username);
    hasher.update(b":");
    hasher.update(realm);
    hasher.update(b":");
    hasher.update(password);
    let out = hasher.finalize();
    let mut key = [0u8; 16];
    key.copy_from_slice(&out);
    key
}

fn encode_xor_addr(addr: SocketAddr, txn_id: &[u8; 12], out: &mut Vec<u8>) {
    let xport = addr.port ^ ((STUN_MAGIC_COOKIE >> 16) as u16);
    match addr.ip {
        IpAddr::V4(octets) => {
            out.push(0);
            out.push(0x01); // IPv4 family
            out.extend_from_slice(&xport.to_be_bytes());
            let cookie_bytes = STUN_MAGIC_COOKIE.to_be_bytes();
            for i in 0..4 {
                out.push(octets[i] ^ cookie_bytes[i]);
            }
        }
        IpAddr::V6(octets) => {
            out.push(0);
            out.push(0x02); // IPv6 family
            out.extend_from_slice(&xport.to_be_bytes());
            let cookie_bytes = STUN_MAGIC_COOKIE.to_be_bytes();
            for i in 0..4 {
                out.push(octets[i] ^ cookie_bytes[i]);
            }
            for i in 0..12 {
                out.push(octets[4 + i] ^ txn_id[i]);
            }
        }
    }
}

fn decode_xor_addr(val: &[u8], txn_id: &[u8; 12]) -> Option<SocketAddr> {
    if val.len() < 4 {
        return None;
    }
    let family = val[1];
    let xport = u16::from_be_bytes([val[2], val[3]]);
    let port = xport ^ ((STUN_MAGIC_COOKIE >> 16) as u16);
    let cookie_bytes = STUN_MAGIC_COOKIE.to_be_bytes();
    match family {
        0x01 => {
            if val.len() != 8 {
                return None;
            }
            let mut ip = [0u8; 4];
            for i in 0..4 {
                ip[i] = val[4 + i] ^ cookie_bytes[i];
            }
            Some(SocketAddr {
                ip: IpAddr::V4(ip),
                port,
            })
        }
        0x02 => {
            if val.len() != 20 {
                return None;
            }
            let mut ip = [0u8; 16];
            for i in 0..4 {
                ip[i] = val[4 + i] ^ cookie_bytes[i];
            }
            for i in 0..12 {
                ip[4 + i] = val[8 + i] ^ txn_id[i];
            }
            Some(SocketAddr {
                ip: IpAddr::V6(ip),
                port,
            })
        }
        _ => None,
    }
}

fn push_tlv(buf: &mut Vec<u8>, attr_type: u16, val: &[u8]) {
    buf.extend_from_slice(&attr_type.to_be_bytes());
    buf.extend_from_slice(&(val.len() as u16).to_be_bytes());
    buf.extend_from_slice(val);
    let pad = (4 - (val.len() & 3)) & 3;
    for _ in 0..pad {
        buf.push(0);
    }
}

impl StunMessage {
    pub fn new(msg_type: u16, txn_id: [u8; 12]) -> Self {
        Self {
            msg_type,
            txn_id,
            attrs: Vec::new(),
            integrity_valid: None,
            fingerprint_valid: None,
        }
    }

    pub fn encode(&self, integrity_key: Option<&[u8]>, add_fingerprint: bool) -> Vec<u8> {
        let mut buf = Vec::with_capacity(128);
        buf.extend_from_slice(&(self.msg_type & 0x3FFF).to_be_bytes());
        buf.extend_from_slice(&0u16.to_be_bytes()); // length placeholder
        buf.extend_from_slice(&STUN_MAGIC_COOKIE.to_be_bytes());
        buf.extend_from_slice(&self.txn_id);

        let mut val_buf = Vec::with_capacity(64);
        for attr in &self.attrs {
            val_buf.clear();
            match attr {
                StunAttr::XorMappedAddr(addr) => {
                    encode_xor_addr(*addr, &self.txn_id, &mut val_buf);
                    push_tlv(&mut buf, ATTR_XOR_MAPPED_ADDR, &val_buf);
                }
                StunAttr::XorRelayedAddr(addr) => {
                    encode_xor_addr(*addr, &self.txn_id, &mut val_buf);
                    push_tlv(&mut buf, ATTR_XOR_RELAYED_ADDR, &val_buf);
                }
                StunAttr::XorPeerAddr(addr) => {
                    encode_xor_addr(*addr, &self.txn_id, &mut val_buf);
                    push_tlv(&mut buf, ATTR_XOR_PEER_ADDR, &val_buf);
                }
                StunAttr::Username(u) => push_tlv(&mut buf, ATTR_USERNAME, u),
                StunAttr::Realm(r) => push_tlv(&mut buf, ATTR_REALM, r),
                StunAttr::Nonce(n) => push_tlv(&mut buf, ATTR_NONCE, n),
                StunAttr::Lifetime(secs) => {
                    push_tlv(&mut buf, ATTR_LIFETIME, &secs.to_be_bytes());
                }
                StunAttr::ChannelNumber(ch) => {
                    val_buf.extend_from_slice(&ch.to_be_bytes());
                    val_buf.extend_from_slice(&[0u8, 0u8]); // RFFU
                    push_tlv(&mut buf, ATTR_CHANNEL_NUMBER, &val_buf);
                }
                StunAttr::RequestedTransport(proto) => {
                    push_tlv(&mut buf, ATTR_REQUESTED_TRANSPORT, &[*proto, 0, 0, 0]);
                }
                StunAttr::EvenPort(r) => {
                    let b = if *r { 0x80 } else { 0x00 };
                    push_tlv(&mut buf, ATTR_EVEN_PORT, &[b]);
                }
                StunAttr::ReservationToken(tok) => {
                    push_tlv(&mut buf, ATTR_RESERVATION_TOKEN, tok);
                }
                StunAttr::DontFragment => {
                    push_tlv(&mut buf, ATTR_DONT_FRAGMENT, &[]);
                }
                StunAttr::Data(d) => {
                    push_tlv(&mut buf, ATTR_DATA, d);
                }
                StunAttr::ErrorCode { code, reason } => {
                    let class = (*code / 100) as u8;
                    let num = (*code % 100) as u8;
                    val_buf.push(0);
                    val_buf.push(0);
                    val_buf.push(class & 0x07);
                    val_buf.push(num);
                    val_buf.extend_from_slice(reason);
                    push_tlv(&mut buf, ATTR_ERROR_CODE, &val_buf);
                }
                StunAttr::MessageIntegrity(_) | StunAttr::Fingerprint(_) => {}
                StunAttr::Unknown(t, d) => push_tlv(&mut buf, *t, d),
            }
        }

        if let Some(key) = integrity_key {
            // Length up to and including MESSAGE-INTEGRITY (4 byte header + 20 byte HMAC)
            let len_with_mi = (buf.len() - STUN_HEADER_LEN + 24) as u16;
            buf[2..4].copy_from_slice(&len_with_mi.to_be_bytes());
            let mut mac = HmacSha1::new_from_slice(key).expect("HMAC accepts any key size");
            mac.update(&buf);
            let tag = mac.finalize().into_bytes();
            push_tlv(&mut buf, ATTR_MESSAGE_INTEGRITY, &tag);
        }

        if add_fingerprint {
            let len_with_fp = (buf.len() - STUN_HEADER_LEN + 8) as u16;
            buf[2..4].copy_from_slice(&len_with_fp.to_be_bytes());
            let crc = crc32fast::hash(&buf) ^ FINGERPRINT_XOR;
            push_tlv(&mut buf, ATTR_FINGERPRINT, &crc.to_be_bytes());
        }

        let final_len = (buf.len() - STUN_HEADER_LEN) as u16;
        buf[2..4].copy_from_slice(&final_len.to_be_bytes());
        buf
    }

    pub fn decode(raw: &[u8], verify_key: Option<&[u8]>) -> Option<Self> {
        if raw.len() < STUN_HEADER_LEN {
            return None;
        }
        // RFC 5389: first 2 bits must be 00
        if (raw[0] & 0xC0) != 0 {
            return None;
        }
        let msg_type = u16::from_be_bytes([raw[0], raw[1]]);
        let msg_len = u16::from_be_bytes([raw[2], raw[3]]) as usize;
        if (msg_len & 3) != 0 || STUN_HEADER_LEN + msg_len > raw.len() {
            return None;
        }
        let cookie = u32::from_be_bytes([raw[4], raw[5], raw[6], raw[7]]);
        if cookie != STUN_MAGIC_COOKIE {
            return None;
        }
        let mut txn_id = [0u8; 12];
        txn_id.copy_from_slice(&raw[8..20]);

        let mut attrs = Vec::new();
        let mut pos = STUN_HEADER_LEN;
        let end = STUN_HEADER_LEN + msg_len;
        let mut integrity_valid = None;
        let mut fingerprint_valid = None;

        while pos + 4 <= end {
            let attr_start = pos;
            let attr_type = u16::from_be_bytes([raw[pos], raw[pos + 1]]);
            let attr_len = u16::from_be_bytes([raw[pos + 2], raw[pos + 3]]) as usize;
            pos += 4;
            if pos + attr_len > end {
                return None;
            }
            let val = &raw[pos..pos + attr_len];
            let padded_len = (attr_len + 3) & !3;
            if pos + padded_len > end {
                return None;
            }
            pos += padded_len;

            match attr_type {
                ATTR_XOR_MAPPED_ADDR => {
                    attrs.push(StunAttr::XorMappedAddr(decode_xor_addr(val, &txn_id)?));
                }
                ATTR_XOR_RELAYED_ADDR => {
                    attrs.push(StunAttr::XorRelayedAddr(decode_xor_addr(val, &txn_id)?));
                }
                ATTR_XOR_PEER_ADDR => {
                    attrs.push(StunAttr::XorPeerAddr(decode_xor_addr(val, &txn_id)?));
                }
                ATTR_USERNAME => attrs.push(StunAttr::Username(val.to_vec())),
                ATTR_REALM => attrs.push(StunAttr::Realm(val.to_vec())),
                ATTR_NONCE => attrs.push(StunAttr::Nonce(val.to_vec())),
                ATTR_LIFETIME if val.len() == 4 => {
                    attrs.push(StunAttr::Lifetime(u32::from_be_bytes([
                        val[0], val[1], val[2], val[3],
                    ])));
                }
                ATTR_CHANNEL_NUMBER if val.len() == 4 => {
                    attrs.push(StunAttr::ChannelNumber(u16::from_be_bytes([val[0], val[1]])));
                }
                ATTR_REQUESTED_TRANSPORT if val.len() == 4 => {
                    attrs.push(StunAttr::RequestedTransport(val[0]));
                }
                ATTR_EVEN_PORT if !val.is_empty() => {
                    attrs.push(StunAttr::EvenPort((val[0] & 0x80) != 0));
                }
                ATTR_RESERVATION_TOKEN if val.len() == 8 => {
                    let mut tok = [0u8; 8];
                    tok.copy_from_slice(val);
                    attrs.push(StunAttr::ReservationToken(tok));
                }
                ATTR_DONT_FRAGMENT => attrs.push(StunAttr::DontFragment),
                ATTR_DATA => attrs.push(StunAttr::Data(val.to_vec())),
                ATTR_ERROR_CODE if val.len() >= 4 => {
                    let class = (val[2] & 0x07) as u16;
                    let num = val[3] as u16;
                    attrs.push(StunAttr::ErrorCode {
                        code: class * 100 + num,
                        reason: val[4..].to_vec(),
                    });
                }
                ATTR_MESSAGE_INTEGRITY if val.len() == 20 => {
                    let mut tag = [0u8; 20];
                    tag.copy_from_slice(val);
                    if let Some(key) = verify_key {
                        let mi_len = (attr_start - STUN_HEADER_LEN + 24) as u16;
                        let mut mac = HmacSha1::new_from_slice(key).ok()?;
                        mac.update(&raw[0..2]);
                        mac.update(&mi_len.to_be_bytes());
                        mac.update(&raw[4..attr_start]);
                        let expected = mac.finalize().into_bytes();
                        integrity_valid = Some(expected.as_slice() == tag.as_slice());
                    }
                    attrs.push(StunAttr::MessageIntegrity(tag));
                }
                ATTR_FINGERPRINT if val.len() == 4 => {
                    let got = u32::from_be_bytes([val[0], val[1], val[2], val[3]]);
                    let fp_len = (attr_start - STUN_HEADER_LEN + 8) as u16;
                    let mut hasher = crc32fast::Hasher::new();
                    hasher.update(&raw[0..2]);
                    hasher.update(&fp_len.to_be_bytes());
                    hasher.update(&raw[4..attr_start]);
                    let expected = hasher.finalize() ^ FINGERPRINT_XOR;
                    fingerprint_valid = Some(expected == got);
                    attrs.push(StunAttr::Fingerprint(got));
                }
                _ => attrs.push(StunAttr::Unknown(attr_type, val.to_vec())),
            }
        }

        Some(Self {
            msg_type,
            txn_id,
            attrs,
            integrity_valid,
            fingerprint_valid,
        })
    }

    pub fn username(&self) -> Option<&[u8]> {
        for a in &self.attrs {
            if let StunAttr::Username(u) = a {
                return Some(u);
            }
        }
        None
    }

    pub fn realm(&self) -> Option<&[u8]> {
        for a in &self.attrs {
            if let StunAttr::Realm(r) = a {
                return Some(r);
            }
        }
        None
    }

    pub fn nonce(&self) -> Option<&[u8]> {
        for a in &self.attrs {
            if let StunAttr::Nonce(n) = a {
                return Some(n);
            }
        }
        None
    }

    pub fn lifetime(&self) -> Option<u32> {
        for a in &self.attrs {
            if let StunAttr::Lifetime(l) = a {
                return Some(*l);
            }
        }
        None
    }

    pub fn channel_number(&self) -> Option<u16> {
        for a in &self.attrs {
            if let StunAttr::ChannelNumber(c) = a {
                return Some(*c);
            }
        }
        None
    }

    pub fn xor_peer_addrs(&self) -> Vec<SocketAddr> {
        let mut res = Vec::new();
        for a in &self.attrs {
            if let StunAttr::XorPeerAddr(addr) = a {
                res.push(*addr);
            }
        }
        res
    }

    pub fn xor_relayed_addr(&self) -> Option<SocketAddr> {
        for a in &self.attrs {
            if let StunAttr::XorRelayedAddr(addr) = a {
                return Some(*addr);
            }
        }
        None
    }

    pub fn requested_transport(&self) -> Option<u8> {
        for a in &self.attrs {
            if let StunAttr::RequestedTransport(p) = a {
                return Some(*p);
            }
        }
        None
    }

    pub fn even_port(&self) -> Option<bool> {
        for a in &self.attrs {
            if let StunAttr::EvenPort(r) = a {
                return Some(*r);
            }
        }
        None
    }

    pub fn reservation_token(&self) -> Option<[u8; 8]> {
        for a in &self.attrs {
            if let StunAttr::ReservationToken(tok) = a {
                return Some(*tok);
            }
        }
        None
    }

    pub fn data(&self) -> Option<&[u8]> {
        for a in &self.attrs {
            if let StunAttr::Data(d) = a {
                return Some(d);
            }
        }
        None
    }

    pub fn error_code(&self) -> Option<u16> {
        for a in &self.attrs {
            if let StunAttr::ErrorCode { code, .. } = a {
                return Some(*code);
            }
        }
        None
    }
}
