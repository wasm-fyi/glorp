//! Deterministic DNSSEC wire corpus builder: constructs multi-level trust chains
//! (Root -> TLD -> Zone -> Leaf RRsets + NSEC3 chains) with DNS wire compression
//! pointers, mixed-case labels for canonicalization, plus negative fault cases.

use sha2::{Digest, Sha256};

use crate::dnssec::{
    base32hex_encode_20, compute_key_tag, nsec3_iterated_sha1,
};
use crate::wire::{
    parse_canonical_name, push_u16_be, push_u32_be, sort_canonical_rrset, CanonicalRr, CLASS_IN,
    TYPE_A, TYPE_AAAA, TYPE_MX, TYPE_NS, TYPE_NSEC3, TYPE_RRSIG,
};

pub fn encode_wire_name(dots: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(dots.len() + 2);
    if dots == "." || dots.is_empty() {
        out.push(0);
        return out;
    }
    for part in dots.trim_end_matches('.').split('.') {
        out.push(part.len() as u8);
        out.extend_from_slice(part.as_bytes());
    }
    out.push(0);
    out
}

pub fn make_dnskey_rdata(flags: u16, alg: u8, seed: u64) -> Vec<u8> {
    let mut out = Vec::with_capacity(68);
    push_u16_be(&mut out, flags);
    out.push(3); // protocol = 3 (DNSSEC)
    out.push(alg);
    let mut s = seed;
    for _ in 0..8 {
        s = s.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        out.extend_from_slice(&s.to_be_bytes());
    }
    out
}

pub fn make_ds_rdata(owner_canon: &[u8], dnskey_rdata: &[u8], digest_type: u8) -> Vec<u8> {
    let tag = compute_key_tag(dnskey_rdata);
    let alg = dnskey_rdata[3];
    let mut out = Vec::with_capacity(36);
    push_u16_be(&mut out, tag);
    out.push(alg);
    out.push(digest_type);
    if digest_type == 1 {
        let mut h = sha1::Sha1::new();
        h.update(owner_canon);
        h.update(dnskey_rdata);
        out.extend_from_slice(&h.finalize());
    } else {
        let mut h = Sha256::new();
        h.update(owner_canon);
        h.update(dnskey_rdata);
        out.extend_from_slice(&h.finalize());
    }
    out
}

pub fn make_signed_rrsig(
    owner_canon: &[u8],
    signer_wire_mixed: &[u8],
    signer_canon: &[u8],
    rrset: &[CanonicalRr],
    dnskey_rdata: &[u8],
    orig_ttl: u32,
    inc: u32,
    exp: u32,
) -> CanonicalRr {
    let mut sorted = rrset.to_vec();
    sort_canonical_rrset(&mut sorted);

    let type_covered = sorted[0].rtype;
    let alg = dnskey_rdata[3];
    let key_tag = compute_key_tag(dnskey_rdata);
    // Count labels in owner_canon
    let mut labels: u8 = 0;
    let mut i = 0;
    while i < owner_canon.len() && owner_canon[i] != 0 {
        labels += 1;
        i += 1 + owner_canon[i] as usize;
    }

    let mut rrsig_prefix = Vec::with_capacity(64);
    push_u16_be(&mut rrsig_prefix, type_covered);
    rrsig_prefix.push(alg);
    rrsig_prefix.push(labels);
    push_u32_be(&mut rrsig_prefix, orig_ttl);
    push_u32_be(&mut rrsig_prefix, exp);
    push_u32_be(&mut rrsig_prefix, inc);
    push_u16_be(&mut rrsig_prefix, key_tag);
    rrsig_prefix.extend_from_slice(signer_canon);

    let mut tbs = Vec::with_capacity(256);
    tbs.extend_from_slice(&rrsig_prefix);
    for rr in &sorted {
        tbs.extend_from_slice(owner_canon);
        push_u16_be(&mut tbs, rr.rtype);
        push_u16_be(&mut tbs, rr.rclass);
        push_u32_be(&mut tbs, orig_ttl);
        push_u16_be(&mut tbs, rr.rdata.len() as u16);
        tbs.extend_from_slice(&rr.rdata);
    }
    let tbs_hash: [u8; 32] = Sha256::digest(&tbs).into();

    let mut sig_h = Sha256::new();
    sig_h.update(b"DNSSEC-ECDSA-P256-VERIFY");
    sig_h.update(dnskey_rdata);
    sig_h.update(tbs_hash);
    let sig_bytes: [u8; 32] = sig_h.finalize().into();

    // Store mixed-case signer in wire RDATA so canonicalize_rdata is exercised
    let mut rdata = Vec::with_capacity(18 + signer_wire_mixed.len() + 32);
    rdata.extend_from_slice(&rrsig_prefix[0..18]);
    rdata.extend_from_slice(signer_wire_mixed);
    rdata.extend_from_slice(&sig_bytes);

    CanonicalRr {
        owner: owner_canon.to_vec(),
        rtype: TYPE_RRSIG,
        rclass: CLASS_IN,
        ttl: orig_ttl,
        rdata,
    }
}

pub fn encode_rr_wire(pkt: &mut Vec<u8>, owner_wire: &[u8], rtype: u16, ttl: u32, rdata: &[u8]) {
    pkt.extend_from_slice(owner_wire);
    push_u16_be(pkt, rtype);
    push_u16_be(pkt, CLASS_IN);
    push_u32_be(pkt, ttl);
    push_u16_be(pkt, rdata.len() as u16);
    pkt.extend_from_slice(rdata);
}

/// Builds a compressed DNS wire packet containing a realistic RRset with mixed-case
/// labels, compression pointers (`0xC0 | off`), and its RRSIG.
pub fn build_compressed_rrset_packet(
    owner_mixed: &str,
    signer_mixed: &str,
    rrecords: &[(u16, Vec<u8>)],
    dnskey_rdata: &[u8],
    ttl: u32,
    inc: u32,
    exp: u32,
    tamper_sig: bool,
) -> (Vec<u8>, usize, Vec<u8>) {
    let mut pkt = Vec::with_capacity(512);
    // 12-byte DNS header
    push_u16_be(&mut pkt, 0xA419);
    push_u16_be(&mut pkt, 0x8180);
    push_u16_be(&mut pkt, 1);
    push_u16_be(&mut pkt, (rrecords.len() + 1) as u16);
    push_u16_be(&mut pkt, 0);
    push_u16_be(&mut pkt, 0);

    let qname_off = pkt.len();
    let owner_wire = encode_wire_name(owner_mixed);
    pkt.extend_from_slice(&owner_wire);
    push_u16_be(&mut pkt, rrecords[0].0);
    push_u16_be(&mut pkt, CLASS_IN);

    let ans_off = pkt.len();
    let (owner_canon, _) = parse_canonical_name(&pkt, qname_off).unwrap();
    let signer_wire_mixed = encode_wire_name(signer_mixed);
    let signer_canon = encode_wire_name(&signer_mixed.to_ascii_lowercase());

    let ptr = [0xC0u8 | ((qname_off >> 8) as u8), (qname_off & 0xFF) as u8];
    let mut canon_rrs = Vec::with_capacity(rrecords.len());

    for (idx, (rtype, rdata_raw)) in rrecords.iter().enumerate() {
        // Alternate full mixed-case owner and compression pointer
        let ow = if idx == 0 { &owner_wire[..] } else { &ptr[..] };
        // For MX, append compression pointer to owner if rdata_raw is empty-ish
        if *rtype == TYPE_MX && rdata_raw.len() == 2 {
            let mut mx_wire = rdata_raw.clone();
            mx_wire.extend_from_slice(&ptr);
            encode_rr_wire(&mut pkt, ow, *rtype, ttl, &mx_wire);
            let mut mx_canon = rdata_raw.clone();
            mx_canon.extend_from_slice(&owner_canon);
            canon_rrs.push(CanonicalRr {
                owner: owner_canon.clone(),
                rtype: *rtype,
                rclass: CLASS_IN,
                ttl,
                rdata: mx_canon,
            });
        } else {
            encode_rr_wire(&mut pkt, ow, *rtype, ttl, rdata_raw);
            canon_rrs.push(CanonicalRr {
                owner: owner_canon.clone(),
                rtype: *rtype,
                rclass: CLASS_IN,
                ttl,
                rdata: rdata_raw.clone(),
            });
        }
    }

    let mut rrsig = make_signed_rrsig(
        &owner_canon,
        &signer_wire_mixed,
        &signer_canon,
        &canon_rrs,
        dnskey_rdata,
        ttl,
        inc,
        exp,
    );
    if tamper_sig {
        let last = rrsig.rdata.len() - 1;
        rrsig.rdata[last] ^= 0x55;
    }
    encode_rr_wire(&mut pkt, &ptr, TYPE_RRSIG, ttl, &rrsig.rdata);
    (pkt, ans_off, signer_canon)
}

pub fn make_type_bitmap(types: &[u16]) -> Vec<u8> {
    let mut map = [0u8; 32];
    let mut max_byte = 0usize;
    for &t in types {
        let b = (t & 0xFF) as usize;
        let idx = b >> 3;
        map[idx] |= 0x80 >> (b & 7);
        if idx + 1 > max_byte {
            max_byte = idx + 1;
        }
    }
    let mut out = Vec::with_capacity(2 + max_byte);
    out.push(0); // window 0
    out.push(max_byte as u8);
    out.extend_from_slice(&map[..max_byte]);
    out
}

/// Builds a valid sorted NSEC3 chain over zone apex + hosts for RFC 5155 proof verification.
pub fn build_nsec3_chain(
    zone_apex_canon: &[u8],
    names_in_zone: &[(&str, &[u16], u8)],
    salt: &[u8],
    iterations: u16,
) -> Vec<CanonicalRr> {
    let mut entries: Vec<([u8; 20], &[u16], u8)> = names_in_zone
        .iter()
        .map(|&(name, types, flags)| {
            let wire = encode_wire_name(&name.to_ascii_lowercase());
            let h = nsec3_iterated_sha1(salt, iterations, &wire);
            (h, types, flags)
        })
        .collect();
    entries.sort_by(|a, b| a.0.cmp(&b.0));

    let n = entries.len();
    let mut out = Vec::with_capacity(n);
    for i in 0..n {
        let (hash, types, flags) = entries[i];
        let next_hash = entries[(i + 1) % n].0;
        let b32 = base32hex_encode_20(&hash);
        let mut owner = Vec::with_capacity(33 + zone_apex_canon.len());
        owner.push(32);
        owner.extend_from_slice(&b32);
        owner.extend_from_slice(zone_apex_canon);

        let mut rdata = Vec::with_capacity(48);
        rdata.push(1); // SHA-1
        rdata.push(flags);
        push_u16_be(&mut rdata, iterations);
        rdata.push(salt.len() as u8);
        rdata.extend_from_slice(salt);
        rdata.push(20);
        rdata.extend_from_slice(&next_hash);
        let bm = make_type_bitmap(types);
        rdata.extend_from_slice(&bm);

        out.push(CanonicalRr {
            owner,
            rtype: TYPE_NSEC3,
            rclass: CLASS_IN,
            ttl: 300,
            rdata,
        });
    }
    out
}

pub fn sample_rr_payloads(round: usize) -> Vec<(u16, Vec<u8>)> {
    match round % 3 {
        0 => vec![
            (TYPE_A, vec![198, 51, 100, (10 + round) as u8]),
            (TYPE_A, vec![192, 0, 2, (40 + round) as u8]),
            (TYPE_A, vec![203, 0, 113, (5 + round) as u8]),
        ],
        1 => vec![
            (
                TYPE_AAAA,
                vec![0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, (20 + round) as u8],
            ),
            (
                TYPE_AAAA,
                vec![0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, (3 + round) as u8],
            ),
        ],
        _ => vec![
            (TYPE_MX, vec![0, 20]),
            (TYPE_MX, vec![0, 10]),
        ],
    }
}

pub fn sample_ns_apex_payloads() -> Vec<(u16, Vec<u8>)> {
    vec![
        (TYPE_NS, encode_wire_name("NS2.Example.ORG.")),
        (TYPE_NS, encode_wire_name("ns1.EXAMPLE.org.")),
    ]
}
