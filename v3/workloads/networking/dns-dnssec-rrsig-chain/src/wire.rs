//! RFC 1035 / RFC 4034 DNS wire-format parser, compression pointer resolver,
//! and DNSSEC canonical RRset wire sorter.

use core::cmp::Ordering;

pub const TYPE_A: u16 = 1;
pub const TYPE_NS: u16 = 2;
pub const TYPE_CNAME: u16 = 5;
pub const TYPE_SOA: u16 = 6;
pub const TYPE_MX: u16 = 15;
pub const TYPE_AAAA: u16 = 28;
pub const TYPE_DS: u16 = 43;
pub const TYPE_RRSIG: u16 = 46;
pub const TYPE_NSEC3: u16 = 50;

pub const CLASS_IN: u16 = 1;

#[inline]
pub fn read_u16_be(buf: &[u8], off: usize) -> Option<u16> {
    let b0 = *buf.get(off)? as u16;
    let b1 = *buf.get(off + 1)? as u16;
    Some((b0 << 8) | b1)
}

#[inline]
pub fn read_u32_be(buf: &[u8], off: usize) -> Option<u32> {
    let b0 = *buf.get(off)? as u32;
    let b1 = *buf.get(off + 1)? as u32;
    let b2 = *buf.get(off + 2)? as u32;
    let b3 = *buf.get(off + 3)? as u32;
    Some((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
}

#[inline]
pub fn push_u16_be(out: &mut Vec<u8>, v: u16) {
    out.push((v >> 8) as u8);
    out.push((v & 0xFF) as u8);
}

#[inline]
pub fn push_u32_be(out: &mut Vec<u8>, v: u32) {
    out.push((v >> 24) as u8);
    out.push(((v >> 16) & 0xFF) as u8);
    out.push(((v >> 8) & 0xFF) as u8);
    out.push((v & 0xFF) as u8);
}

/// Decompresses and lowercases a DNS domain name from `packet` starting at `offset`
/// per RFC 4034 §6.1 / §6.2. Returns `(canonical_wire_bytes, next_offset_after_name)`.
pub fn parse_canonical_name(packet: &[u8], start_offset: usize) -> Result<(Vec<u8>, usize), i32> {
    let mut out = Vec::with_capacity(64);
    let mut cur = start_offset;
    let mut end_offset = 0usize;
    let mut jumped = false;
    let mut jumps = 0usize;

    loop {
        let len_byte = *packet.get(cur).ok_or(-101)?;
        let tag = len_byte & 0xC0;
        if tag == 0xC0 {
            let b1 = *packet.get(cur + 1).ok_or(-101)?;
            let ptr = (((len_byte & 0x3F) as usize) << 8) | (b1 as usize);
            if ptr >= packet.len() {
                return Err(-101);
            }
            if !jumped {
                end_offset = cur + 2;
                jumped = true;
            }
            jumps += 1;
            if jumps > 16 {
                return Err(-101);
            }
            cur = ptr;
        } else if tag == 0 {
            if len_byte == 0 {
                out.push(0);
                if !jumped {
                    end_offset = cur + 1;
                }
                break;
            }
            let llen = len_byte as usize;
            if out.len() + 1 + llen > 255 {
                return Err(-101);
            }
            let label = packet.get(cur + 1..cur + 1 + llen).ok_or(-101)?;
            out.push(len_byte);
            for &ch in label {
                out.push(if ch.is_ascii_uppercase() { ch + 32 } else { ch });
            }
            cur += 1 + llen;
        } else {
            return Err(-101);
        }
    }

    Ok((out, end_offset))
}

/// Splits a canonical wire name into individual label slices (excluding root 0).
pub fn split_labels(canon_wire: &[u8]) -> Result<Vec<&[u8]>, i32> {
    let mut labels = Vec::with_capacity(8);
    let mut i = 0usize;
    while i < canon_wire.len() {
        let l = canon_wire[i] as usize;
        if l == 0 {
            if i + 1 != canon_wire.len() {
                return Err(-101);
            }
            return Ok(labels);
        }
        if l > 63 || i + 1 + l >= canon_wire.len() {
            return Err(-101);
        }
        labels.push(&canon_wire[i + 1..i + 1 + l]);
        i += 1 + l;
    }
    Err(-101)
}

/// RFC 4034 §6.1 Canonical DNS Name Order (rightmost label first).
pub fn cmp_canonical_name(a: &[u8], b: &[u8]) -> Result<Ordering, i32> {
    let la = split_labels(a)?;
    let lb = split_labels(b)?;
    let mut ia = la.len();
    let mut ib = lb.len();
    while ia > 0 && ib > 0 {
        ia -= 1;
        ib -= 1;
        let ord = la[ia].cmp(lb[ib]);
        if ord != Ordering::Equal {
            return Ok(ord);
        }
    }
    Ok(la.len().cmp(&lb.len()))
}

/// Canonicalizes RDATA for RR types containing embedded domain names (RFC 4034 §6.2).
pub fn canonicalize_rdata(packet: &[u8], rtype: u16, rdata_off: usize, rdlen: usize) -> Result<Vec<u8>, i32> {
    let rdata = packet.get(rdata_off..rdata_off + rdlen).ok_or(-101)?;
    match rtype {
        TYPE_NS | TYPE_CNAME => {
            let (name, _) = parse_canonical_name(packet, rdata_off)?;
            Ok(name)
        }
        TYPE_MX => {
            if rdlen < 3 {
                return Err(-101);
            }
            let mut out = Vec::with_capacity(rdlen + 16);
            out.extend_from_slice(&rdata[0..2]);
            let (exch, _) = parse_canonical_name(packet, rdata_off + 2)?;
            out.extend_from_slice(&exch);
            Ok(out)
        }
        TYPE_SOA => {
            let (mname, p1) = parse_canonical_name(packet, rdata_off)?;
            let (rname, p2) = parse_canonical_name(packet, p1)?;
            let rest = packet.get(p2..p2 + 20).ok_or(-101)?;
            let mut out = Vec::with_capacity(mname.len() + rname.len() + 20);
            out.extend_from_slice(&mname);
            out.extend_from_slice(&rname);
            out.extend_from_slice(rest);
            Ok(out)
        }
        TYPE_RRSIG => {
            if rdlen < 19 {
                return Err(-101);
            }
            let mut out = Vec::with_capacity(rdlen + 16);
            out.extend_from_slice(&rdata[0..18]);
            let (signer, sig_off) = parse_canonical_name(packet, rdata_off + 18)?;
            out.extend_from_slice(&signer);
            let sig_bytes = packet.get(sig_off..rdata_off + rdlen).ok_or(-101)?;
            out.extend_from_slice(sig_bytes);
            Ok(out)
        }
        _ => Ok(rdata.to_vec()),
    }
}

#[derive(Clone)]
pub struct CanonicalRr {
    pub owner: Vec<u8>,
    pub rtype: u16,
    pub rclass: u16,
    pub ttl: u32,
    pub rdata: Vec<u8>,
}

/// Parses an RR from `packet` at `off`, returning `(CanonicalRr, next_offset)`.
pub fn parse_rr(packet: &[u8], off: usize) -> Result<(CanonicalRr, usize), i32> {
    let (owner, pos) = parse_canonical_name(packet, off)?;
    let rtype = read_u16_be(packet, pos).ok_or(-101)?;
    let rclass = read_u16_be(packet, pos + 2).ok_or(-101)?;
    let ttl = read_u32_be(packet, pos + 4).ok_or(-101)?;
    let rdlen = read_u16_be(packet, pos + 8).ok_or(-101)? as usize;
    let rdata_off = pos + 10;
    if rdata_off + rdlen > packet.len() {
        return Err(-101);
    }
    let rdata = canonicalize_rdata(packet, rtype, rdata_off, rdlen)?;
    Ok((
        CanonicalRr {
            owner,
            rtype,
            rclass,
            ttl,
            rdata,
        },
        rdata_off + rdlen,
    ))
}

/// RFC 4034 §6.3 Canonical RRset Ordering: sorts canonical RDATA lexicographically
/// and removes duplicates.
pub fn sort_canonical_rrset(rrset: &mut Vec<CanonicalRr>) {
    rrset.sort_by(|a, b| {
        cmp_canonical_name(&a.owner, &b.owner)
            .unwrap_or(Ordering::Equal)
            .then_with(|| a.rdata.cmp(&b.rdata))
    });
    rrset.dedup_by(|a, b| a.owner == b.owner && a.ttl == b.ttl && a.rdata == b.rdata);
}

/// Checks if `ancestor` is equal to or a parent suffix of `descendant` in canonical wire form.
pub fn is_subdomain(descendant: &[u8], ancestor: &[u8]) -> Result<bool, i32> {
    let ld = split_labels(descendant)?;
    let la = split_labels(ancestor)?;
    if la.len() > ld.len() {
        return Ok(false);
    }
    let diff = ld.len() - la.len();
    Ok(ld[diff..] == la[..])
}
