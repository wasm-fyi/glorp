use alloc::vec::Vec;
use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use core::arch::wasm32::*;

const BEGIN_PREFIX: &[u8] = b"-----BEGIN ";
const END_PREFIX: &[u8] = b"-----END ";
const BOUNDARY_SUFFIX: &[u8] = b"-----";

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BlockStatus {
    ValidDer,
    ValidNonDer,
    LabelMismatch,
    InvalidBase64,
    MissingEnd,
}

pub struct PemBlock {
    pub label_start: usize,
    pub label_len: usize,
    pub payload_start: usize,
    pub payload_end: usize,
    pub header_count: u16,
    pub der_tag: i8,
    pub der_declared_len: usize,
    pub decoded_len: usize,
    pub decoded_checksum: u32,
    pub status: BlockStatus,
}

pub struct ScanStats {
    pub blocks: Vec<PemBlock>,
    pub dash_runs_seen: u32,
    pub garbage_bytes_skipped: u32,
}

/// Locate the next position >= `start` containing a dash `'-'` using `simd128` `i8x16.eq`.
#[inline]
pub fn simd_find_dash(data: &[u8], start: usize) -> Option<usize> {
    let len = data.len();
    let mut i = start;
    let dash = i8x16_splat(b'-' as i8);

    while i + 16 <= len {
        // Safety: i + 16 <= len guarantees valid unaligned 16-byte load.
        let chunk = unsafe { v128_load(data.as_ptr().add(i) as *const v128) };
        let eq = i8x16_eq(chunk, dash);
        let mask = i8x16_bitmask(eq) as u32;
        if mask != 0 {
            return Some(i + mask.trailing_zeros() as usize);
        }
        i += 16;
    }

    while i < len {
        if data[i] == b'-' {
            return Some(i);
        }
        i += 1;
    }
    None
}

/// Find the next 5-dash run (`-----`) at or after `start` using `simd_find_dash`.
pub fn find_five_dashes(data: &[u8], mut pos: usize, runs_seen: &mut u32) -> Option<usize> {
    while let Some(d) = simd_find_dash(data, pos) {
        *runs_seen += 1;
        if d + 5 <= data.len()
            && data[d] == b'-'
            && data[d + 1] == b'-'
            && data[d + 2] == b'-'
            && data[d + 3] == b'-'
            && data[d + 4] == b'-'
        {
            return Some(d);
        }
        pos = d + 1;
        while pos < data.len() && data[pos] == b'-' {
            pos += 1;
        }
    }
    None
}

#[inline]
fn is_valid_label_char(b: u8) -> bool {
    b.is_ascii_uppercase() || b.is_ascii_digit() || b == b' ' || b == b'-'
}

fn parse_boundary_line(data: &[u8], pos: usize, prefix: &[u8]) -> Option<(usize, usize, usize)> {
    if pos > 0 && data[pos - 1] != b'\n' && data[pos - 1] != b'\r' {
        return None;
    }
    if pos + prefix.len() > data.len() || &data[pos..pos + prefix.len()] != prefix {
        return None;
    }
    let label_start = pos + prefix.len();
    let mut i = label_start;
    while i < data.len() && data[i] != b'\n' && data[i] != b'\r' {
        if i + BOUNDARY_SUFFIX.len() <= data.len()
            && &data[i..i + BOUNDARY_SUFFIX.len()] == BOUNDARY_SUFFIX
        {
            let label_len = i - label_start;
            if label_len == 0 {
                return None;
            }
            for &ch in &data[label_start..i] {
                if !is_valid_label_char(ch) {
                    return None;
                }
            }
            let mut after = i + BOUNDARY_SUFFIX.len();
            while after < data.len() && (data[after] == b' ' || data[after] == b'\t') {
                after += 1;
            }
            if after < data.len() {
                if data[after] == b'\r' {
                    after += 1;
                }
                if after < data.len() && data[after] == b'\n' {
                    after += 1;
                } else if after < data.len() {
                    return None;
                }
            }
            return Some((label_start, label_len, after));
        }
        i += 1;
    }
    None
}

/// Strip ASCII whitespace (`\r`, `\n`, `' '`, `\t`) using simd128 fast-path for clean 16-byte lines.
fn compact_base64_payload(slice: &[u8], out: &mut Vec<u8>) {
    out.clear();
    out.reserve(slice.len());
    let sp = i8x16_splat(b' ' as i8);
    let lf = i8x16_splat(b'\n' as i8);
    let cr = i8x16_splat(b'\r' as i8);
    let tab = i8x16_splat(b'\t' as i8);

    let mut i = 0usize;
    while i + 16 <= slice.len() {
        let v = unsafe { v128_load(slice.as_ptr().add(i) as *const v128) };
        let ws = v128_or(
            v128_or(i8x16_eq(v, sp), i8x16_eq(v, lf)),
            v128_or(i8x16_eq(v, cr), i8x16_eq(v, tab)),
        );
        if i8x16_bitmask(ws) == 0 {
            out.extend_from_slice(&slice[i..i + 16]);
            i += 16;
            continue;
        }
        for j in 0..16 {
            let b = slice[i + j];
            if !matches!(b, b' ' | b'\n' | b'\r' | b'\t') {
                out.push(b);
            }
        }
        i += 16;
    }
    while i < slice.len() {
        let b = slice[i];
        if !matches!(b, b' ' | b'\n' | b'\r' | b'\t') {
            out.push(b);
        }
        i += 1;
    }
}

fn inspect_asn1_der(der: &[u8]) -> (i8, usize, bool) {
    if der.len() < 2 {
        return (-1, 0, false);
    }
    let tag = der[0] as i8;
    let len_byte = der[1];
    if len_byte & 0x80 == 0 {
        let decl = len_byte as usize;
        return (tag, decl, der[0] == 0x30 && 2 + decl == der.len());
    }
    let num_octets = (len_byte & 0x7f) as usize;
    if num_octets == 0 || num_octets > 4 || 2 + num_octets > der.len() {
        return (tag, 0, false);
    }
    let mut decl = 0usize;
    for &b in &der[2..2 + num_octets] {
        decl = (decl << 8) | (b as usize);
    }
    let ok = der[0] == 0x30 && 2 + num_octets + decl == der.len();
    (tag, decl, ok)
}

pub fn scan_pem_stream(data: &[u8]) -> ScanStats {
    let mut blocks = Vec::new();
    let mut dash_runs_seen = 0u32;
    let mut garbage_bytes_skipped = 0u32;
    let mut pos = 0usize;
    let mut b64_scratch = Vec::with_capacity(2048);

    while let Some(dash_pos) = find_five_dashes(data, pos, &mut dash_runs_seen) {
        if let Some((label_start, label_len, mut body_start)) =
            parse_boundary_line(data, dash_pos, BEGIN_PREFIX)
        {
            garbage_bytes_skipped += (dash_pos - pos) as u32;

            // Optional RFC 1421 encapsulated headers (e.g. Proc-Type: 4,ENCRYPTED)
            let mut header_count = 0u16;
            loop {
                let line_start = body_start;
                let mut line_end = line_start;
                while line_end < data.len() && data[line_end] != b'\n' {
                    line_end += 1;
                }
                let line = &data[line_start..line_end];
                if line.contains(&b':') {
                    header_count += 1;
                    body_start = if line_end < data.len() { line_end + 1 } else { line_end };
                } else {
                    break;
                }
            }

            let mut scan = body_start;
            let mut found_end = None;
            while let Some(end_dash) = find_five_dashes(data, scan, &mut dash_runs_seen) {
                if let Some((end_lbl_start, end_lbl_len, after_end)) =
                    parse_boundary_line(data, end_dash, END_PREFIX)
                {
                    found_end = Some((end_dash, end_lbl_start, end_lbl_len, after_end));
                    break;
                }
                scan = end_dash + 5;
            }

            match found_end {
                Some((end_dash, end_lbl_start, end_lbl_len, after_end)) => {
                    let begin_lbl = &data[label_start..label_start + label_len];
                    let end_lbl = &data[end_lbl_start..end_lbl_start + end_lbl_len];
                    if begin_lbl != end_lbl {
                        blocks.push(PemBlock {
                            label_start,
                            label_len,
                            payload_start: body_start,
                            payload_end: end_dash,
                            header_count,
                            der_tag: -1,
                            der_declared_len: 0,
                            decoded_len: 0,
                            decoded_checksum: 0,
                            status: BlockStatus::LabelMismatch,
                        });
                        pos = after_end;
                        continue;
                    }

                    compact_base64_payload(&data[body_start..end_dash], &mut b64_scratch);
                    match STANDARD.decode(&b64_scratch) {
                        Ok(der) => {
                            let (der_tag, der_declared_len, is_valid_der) = inspect_asn1_der(&der);
                            let mut csum = 0x811c9dc5u32;
                            for &b in &der {
                                // Sign-extend signed byte into i32 for checksum mixing
                                let sb = (b as i8) as i32;
                                csum = csum.wrapping_mul(16777619) ^ (sb as u32);
                            }
                            blocks.push(PemBlock {
                                label_start,
                                label_len,
                                payload_start: body_start,
                                payload_end: end_dash,
                                header_count,
                                der_tag,
                                der_declared_len,
                                decoded_len: der.len(),
                                decoded_checksum: csum,
                                status: if is_valid_der {
                                    BlockStatus::ValidDer
                                } else {
                                    BlockStatus::ValidNonDer
                                },
                            });
                        }
                        Err(_) => {
                            blocks.push(PemBlock {
                                label_start,
                                label_len,
                                payload_start: body_start,
                                payload_end: end_dash,
                                header_count,
                                der_tag: -2,
                                der_declared_len: 0,
                                decoded_len: 0,
                                decoded_checksum: 0,
                                status: BlockStatus::InvalidBase64,
                            });
                        }
                    }
                    pos = after_end;
                }
                None => {
                    blocks.push(PemBlock {
                        label_start,
                        label_len,
                        payload_start: body_start,
                        payload_end: data.len(),
                        header_count,
                        der_tag: -3,
                        der_declared_len: 0,
                        decoded_len: 0,
                        decoded_checksum: 0,
                        status: BlockStatus::MissingEnd,
                    });
                    break;
                }
            }
        } else {
            pos = dash_pos + 5;
        }
    }

    ScanStats {
        blocks,
        dash_runs_seen,
        garbage_bytes_skipped,
    }
}
