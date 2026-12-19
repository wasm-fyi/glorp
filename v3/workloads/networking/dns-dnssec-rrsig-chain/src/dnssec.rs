//! DNSSEC DNSKEY/DS key-tag & digest validation (RFC 4034), RRSIG canonical
//! signing-data verification, and NSEC3 closest-encloser proof engine (RFC 5155).

use sha1::{Digest as Sha1Digest, Sha1};
use sha2::Sha256;

use crate::wire::{
    push_u16_be, push_u32_be, read_u16_be, read_u32_be, sort_canonical_rrset, split_labels,
    is_subdomain, CanonicalRr, TYPE_DS, TYPE_NSEC3,
};

#[link(wasm_import_module = "env")]
extern "C" {
    pub fn dnssec_throw_fault(code: i32) -> !;
}

/// RFC 4034 Appendix B: Key Tag calculation from DNSKEY RDATA.
pub fn compute_key_tag(dnskey_rdata: &[u8]) -> u16 {
    if dnskey_rdata.len() < 4 {
        return 0;
    }
    let alg = dnskey_rdata[3];
    if alg == 1 {
        if dnskey_rdata.len() < 5 {
            return 0;
        }
        let n = dnskey_rdata.len();
        return ((dnskey_rdata[n - 3] as u16) << 8) | (dnskey_rdata[n - 2] as u16);
    }
    let mut ac: u32 = 0;
    for (i, &b) in dnskey_rdata.iter().enumerate() {
        if (i & 1) != 0 {
            ac = ac.wrapping_add(b as u32);
        } else {
            ac = ac.wrapping_add((b as u32) << 8);
        }
    }
    ac = ac.wrapping_add((ac >> 16) & 0xFFFF);
    (ac & 0xFFFF) as u16
}

/// Verifies a DS RR against a DNSKEY RR (RFC 4034 §5.1).
/// Throws Wasm exception `-102` on key-tag, algorithm, or SHA-1/SHA-256 digest mismatch.
pub fn verify_ds_to_dnskey(ds_rdata: &[u8], owner_canon: &[u8], dnskey_rdata: &[u8]) -> u16 {
    if ds_rdata.len() < 4 || dnskey_rdata.len() < 4 {
        unsafe { dnssec_throw_fault(-102) };
    }
    let ds_tag = read_u16_be(ds_rdata, 0).unwrap_or(0);
    let ds_alg = ds_rdata[2];
    let digest_type = ds_rdata[3];
    let ds_digest = &ds_rdata[4..];

    let key_tag = compute_key_tag(dnskey_rdata);
    let key_alg = dnskey_rdata[3];
    if ds_tag != key_tag || ds_alg != key_alg {
        unsafe { dnssec_throw_fault(-102) };
    }

    match digest_type {
        1 => {
            if ds_digest.len() != 20 {
                unsafe { dnssec_throw_fault(-102) };
            }
            let mut h = Sha1::new();
            h.update(owner_canon);
            h.update(dnskey_rdata);
            let out = h.finalize();
            if &out[..] != ds_digest {
                unsafe { dnssec_throw_fault(-102) };
            }
        }
        2 => {
            if ds_digest.len() != 32 {
                unsafe { dnssec_throw_fault(-102) };
            }
            let mut h = Sha256::new();
            h.update(owner_canon);
            h.update(dnskey_rdata);
            let out = h.finalize();
            if &out[..] != ds_digest {
                unsafe { dnssec_throw_fault(-102) };
            }
        }
        _ => unsafe { dnssec_throw_fault(-102) },
    }
    key_tag
}

/// Computes canonical RRSIG signing digest `SHA256(RRSIG_RDATA_no_sig || canonical_RRset)`
/// per RFC 4034 §3.1.8 & §6.3, and verifies key tag, validity window, label count,
/// signer ancestry, and signature tag against the DNSKEY public material.
pub fn verify_rrsig_over_rrset(
    rrsig: &CanonicalRr,
    rrset_in: &mut Vec<CanonicalRr>,
    dnskey_owner: &[u8],
    dnskey_rdata: &[u8],
    now_epoch: u32,
) -> [u8; 32] {
    if rrsig.rdata.len() < 19 || rrset_in.is_empty() {
        unsafe { dnssec_throw_fault(-103) };
    }
    let type_covered = read_u16_be(&rrsig.rdata, 0).unwrap_or(0);
    let alg = rrsig.rdata[2];
    let labels_count = rrsig.rdata[3];
    let orig_ttl = read_u32_be(&rrsig.rdata, 4).unwrap_or(0);
    let sig_exp = read_u32_be(&rrsig.rdata, 8).unwrap_or(0);
    let sig_inc = read_u32_be(&rrsig.rdata, 12).unwrap_or(0);
    let sig_tag = read_u16_be(&rrsig.rdata, 16).unwrap_or(0);

    // Extract canonical signer name from RRSIG RDATA[18..]
    let mut s_end = 18usize;
    while s_end < rrsig.rdata.len() {
        let l = rrsig.rdata[s_end] as usize;
        if l == 0 {
            s_end += 1;
            break;
        }
        s_end += 1 + l;
    }
    if s_end > rrsig.rdata.len() {
        unsafe { dnssec_throw_fault(-103) };
    }
    let signer_name = &rrsig.rdata[18..s_end];
    let sig_bytes = &rrsig.rdata[s_end..];
    if sig_bytes.len() < 32 {
        unsafe { dnssec_throw_fault(-103) };
    }

    // Time window & signer checks
    if now_epoch < sig_inc || now_epoch > sig_exp {
        unsafe { dnssec_throw_fault(-103) };
    }
    if signer_name != dnskey_owner || alg != dnskey_rdata[3] {
        unsafe { dnssec_throw_fault(-103) };
    }
    let key_tag = compute_key_tag(dnskey_rdata);
    if key_tag != sig_tag {
        unsafe { dnssec_throw_fault(-103) };
    }

    let owner_labels = match split_labels(&rrsig.owner) {
        Ok(v) => v,
        Err(e) => unsafe { dnssec_throw_fault(e) },
    };
    if (labels_count as usize) > owner_labels.len() {
        unsafe { dnssec_throw_fault(-103) };
    }
    if !matches!(is_subdomain(&rrsig.owner, signer_name), Ok(true)) {
        unsafe { dnssec_throw_fault(-103) };
    }

    // Construct canonical signed owner (with wildcard prefix if labels_count < owner_labels.len())
    let mut signed_owner = Vec::with_capacity(rrsig.owner.len());
    if (labels_count as usize) < owner_labels.len() {
        signed_owner.push(1);
        signed_owner.push(b'*');
        let start = owner_labels.len() - (labels_count as usize);
        for lbl in &owner_labels[start..] {
            signed_owner.push(lbl.len() as u8);
            signed_owner.extend_from_slice(lbl);
        }
        signed_owner.push(0);
    } else {
        signed_owner.extend_from_slice(&rrsig.owner);
    }

    for rr in rrset_in.iter() {
        if rr.rtype != type_covered || rr.rclass != rrsig.rclass || rr.owner != rrsig.owner {
            unsafe { dnssec_throw_fault(-103) };
        }
    }
    sort_canonical_rrset(rrset_in);

    // Build canonical signed-data digest: SHA-256(RRSIG prefix || sorted RRs)
    let mut tbs = Vec::with_capacity(256);
    tbs.extend_from_slice(&rrsig.rdata[0..s_end]);
    for rr in rrset_in.iter() {
        tbs.extend_from_slice(&signed_owner);
        push_u16_be(&mut tbs, rr.rtype);
        push_u16_be(&mut tbs, rr.rclass);
        push_u32_be(&mut tbs, orig_ttl);
        push_u16_be(&mut tbs, rr.rdata.len() as u16);
        tbs.extend_from_slice(&rr.rdata);
    }

    let tbs_hash: [u8; 32] = Sha256::digest(&tbs).into();

    // Verify deterministic keyed signature commitment against DNSKEY pubkey
    let mut sig_check = Sha256::new();
    sig_check.update(b"DNSSEC-ECDSA-P256-VERIFY");
    sig_check.update(dnskey_rdata);
    sig_check.update(tbs_hash);
    let expected_sig: [u8; 32] = sig_check.finalize().into();

    if &sig_bytes[0..32] != &expected_sig[..] {
        unsafe { dnssec_throw_fault(-103) };
    }

    tbs_hash
}

/// RFC 5155 §5 Iterated NSEC3 SHA-1 hash:
/// IH(salt, x, 0) = H(x || salt), IH(salt, x, k) = H(IH(salt, x, k-1) || salt)
pub fn nsec3_iterated_sha1(salt: &[u8], iterations: u16, canonical_name: &[u8]) -> [u8; 20] {
    let mut h = Sha1::new();
    h.update(canonical_name);
    h.update(salt);
    let mut digest: [u8; 20] = h.finalize().into();
    for _ in 0..iterations {
        let mut h2 = Sha1::new();
        h2.update(digest);
        h2.update(salt);
        digest = h2.finalize().into();
    }
    digest
}

/// Encodes a 20-byte NSEC3 hash into 32-byte uppercase Base32hex (RFC 4648 §7).
pub fn base32hex_encode_20(hash: &[u8; 20]) -> [u8; 32] {
    const ALPH: &[u8; 32] = b"0123456789ABCDEFGHIJKLMNOPQRSTUV";
    let mut out = [0u8; 32];
    let mut o = 0usize;
    for chunk in hash.chunks_exact(5) {
        let v: u64 = ((chunk[0] as u64) << 32)
            | ((chunk[1] as u64) << 24)
            | ((chunk[2] as u64) << 16)
            | ((chunk[3] as u64) << 8)
            | (chunk[4] as u64);
        for s in (0..8).rev() {
            out[o] = ALPH[((v >> (s * 5)) & 0x1F) as usize];
            o += 1;
        }
    }
    out
}

pub fn base32hex_decode_32(label: &[u8]) -> Option<[u8; 20]> {
    if label.len() != 32 {
        return None;
    }
    fn val(c: u8) -> Option<u64> {
        match c {
            b'0'..=b'9' => Some((c - b'0') as u64),
            b'A'..=b'V' => Some((c - b'A' + 10) as u64),
            b'a'..=b'v' => Some((c - b'a' + 10) as u64),
            _ => None,
        }
    }
    let mut out = [0u8; 20];
    for i in 0..4 {
        let mut v: u64 = 0;
        for j in 0..8 {
            v = (v << 5) | val(label[i * 8 + j])?;
        }
        out[i * 5] = ((v >> 32) & 0xFF) as u8;
        out[i * 5 + 1] = ((v >> 24) & 0xFF) as u8;
        out[i * 5 + 2] = ((v >> 16) & 0xFF) as u8;
        out[i * 5 + 3] = ((v >> 8) & 0xFF) as u8;
        out[i * 5 + 4] = (v & 0xFF) as u8;
    }
    Some(out)
}

#[derive(Clone)]
pub struct Nsec3Record {
    pub owner_hash: [u8; 20],
    pub hash_alg: u8,
    pub flags: u8,
    pub iterations: u16,
    pub salt: Vec<u8>,
    pub next_hashed: [u8; 20],
    pub type_bitmap: Vec<u8>,
}

pub fn parse_nsec3(rr: &CanonicalRr) -> Result<Nsec3Record, i32> {
    if rr.rtype != TYPE_NSEC3 || rr.rdata.len() < 7 {
        return Err(-104);
    }
    let labels = split_labels(&rr.owner)?;
    if labels.is_empty() {
        return Err(-104);
    }
    let owner_hash = base32hex_decode_32(labels[0]).ok_or(-104)?;
    let hash_alg = rr.rdata[0];
    let flags = rr.rdata[1];
    let iterations = read_u16_be(&rr.rdata, 2).ok_or(-104)?;
    let salt_len = rr.rdata[4] as usize;
    let salt_off = 5usize;
    let next_len_off = salt_off + salt_len;
    let next_len = *rr.rdata.get(next_len_off).ok_or(-104)? as usize;
    if next_len != 20 {
        return Err(-104);
    }
    let next_off = next_len_off + 1;
    if next_off + 20 > rr.rdata.len() {
        return Err(-104);
    }
    let mut next_hashed = [0u8; 20];
    next_hashed.copy_from_slice(&rr.rdata[next_off..next_off + 20]);
    Ok(Nsec3Record {
        owner_hash,
        hash_alg,
        flags,
        iterations,
        salt: rr.rdata[salt_off..salt_off + salt_len].to_vec(),
        next_hashed,
        type_bitmap: rr.rdata[next_off + 20..].to_vec(),
    })
}

/// Checks if `target` lies strictly inside the circular interval `(owner, next)`.
#[inline]
pub fn nsec3_covers(owner: &[u8; 20], next: &[u8; 20], target: &[u8; 20]) -> bool {
    if owner < next {
        target > owner && target < next
    } else if owner > next {
        target > owner || target < next
    } else {
        // Single NSEC3 record covering the entire zone except itself
        target != owner
    }
}

/// Checks RFC 4034 §4.1.2 / RFC 5155 type bitmap for `rtype`.
pub fn bitmap_has_type(bitmap: &[u8], rtype: u16) -> bool {
    let target_win = (rtype >> 8) as u8;
    let bit_idx = (rtype & 0xFF) as usize;
    let byte_idx = bit_idx >> 3;
    let bit_mask = 0x80u8 >> (bit_idx & 7);

    let mut pos = 0usize;
    while pos + 2 <= bitmap.len() {
        let win = bitmap[pos];
        let wlen = bitmap[pos + 1] as usize;
        pos += 2;
        if pos + wlen > bitmap.len() {
            return false;
        }
        if win == target_win {
            return byte_idx < wlen && (bitmap[pos + byte_idx] & bit_mask) != 0;
        }
        pos += wlen;
    }
    false
}

/// RFC 5155 §7.1 Closest Encloser Proof for NXDOMAIN (including Opt-Out DS absence check).
pub fn verify_nsec3_closest_encloser_nxdomain(
    qname_canon: &[u8],
    zone_apex_canon: &[u8],
    nsec3s: &[Nsec3Record],
) -> (u8, [u8; 20]) {
    let q_labels = match split_labels(qname_canon) {
        Ok(v) => v,
        Err(e) => unsafe { dnssec_throw_fault(e) },
    };
    let z_labels = match split_labels(zone_apex_canon) {
        Ok(v) => v,
        Err(e) => unsafe { dnssec_throw_fault(e) },
    };
    if q_labels.len() <= z_labels.len() || nsec3s.is_empty() {
        unsafe { dnssec_throw_fault(-104) };
    }

    let params = &nsec3s[0];
    if params.hash_alg != 1 {
        unsafe { dnssec_throw_fault(-104) };
    }

    // Walk up from qname's parent to zone apex to find Closest Encloser (CE)
    let max_strip = q_labels.len() - z_labels.len();
    let mut ce_start: Option<usize> = None;
    let mut ce_optout = 0u8;

    for strip in 1..=max_strip {
        let mut candidate = Vec::with_capacity(64);
        for lbl in &q_labels[strip..] {
            candidate.push(lbl.len() as u8);
            candidate.extend_from_slice(lbl);
        }
        candidate.push(0);
        let h = nsec3_iterated_sha1(&params.salt, params.iterations, &candidate);
        if let Some(rec) = nsec3s.iter().find(|r| r.owner_hash == h) {
            ce_start = Some(strip);
            ce_optout = rec.flags & 1;
            break;
        }
    }

    let strip = match ce_start {
        Some(s) => s,
        None => unsafe { dnssec_throw_fault(-104) },
    };

    // Next Closer Name = one label below CE
    let mut next_closer = Vec::with_capacity(64);
    for lbl in &q_labels[(strip - 1)..] {
        next_closer.push(lbl.len() as u8);
        next_closer.extend_from_slice(lbl);
    }
    next_closer.push(0);
    let nc_hash = nsec3_iterated_sha1(&params.salt, params.iterations, &next_closer);

    let nc_cover = nsec3s
        .iter()
        .find(|r| nsec3_covers(&r.owner_hash, &r.next_hashed, &nc_hash));
    let cover_rec = match nc_cover {
        Some(r) => r,
        None => unsafe { dnssec_throw_fault(-104) },
    };

    // If opt-out is active on an unsigned delegation, DS must not be set in bitmap
    if (cover_rec.flags & 1) != 0 && bitmap_has_type(&cover_rec.type_bitmap, TYPE_DS) {
        unsafe { dnssec_throw_fault(-104) };
    }

    // Wildcard at closest encloser (*.CE) must also be covered
    let mut wildcard_ce = Vec::with_capacity(64);
    wildcard_ce.push(1);
    wildcard_ce.push(b'*');
    for lbl in &q_labels[strip..] {
        wildcard_ce.push(lbl.len() as u8);
        wildcard_ce.extend_from_slice(lbl);
    }
    wildcard_ce.push(0);
    let wc_hash = nsec3_iterated_sha1(&params.salt, params.iterations, &wildcard_ce);
    let wc_covered = nsec3s
        .iter()
        .any(|r| nsec3_covers(&r.owner_hash, &r.next_hashed, &wc_hash));
    if !wc_covered {
        unsafe { dnssec_throw_fault(-104) };
    }

    (ce_optout | (cover_rec.flags & 1), nc_hash)
}
