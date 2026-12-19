use alloc::vec::Vec;
use crate::simd_scan::{BencodeSpan, ScanError, ScanOutput, TokenKind};

pub fn scan_bencode_scalar(data: &[u8]) -> Result<ScanOutput, ScanError> {
    if data.is_empty() {
        return Err(ScanError::Empty);
    }
    let mut spans = Vec::with_capacity(data.len() / 6 + 8);
    let mut max_depth: u16 = 0;
    let mut total_string_bytes = 0usize;
    let next = parse_item(data, 0, 0, &mut max_depth, &mut total_string_bytes, &mut spans)?;
    if next != data.len() {
        return Err(ScanError::TrailingBytes);
    }
    Ok(ScanOutput {
        spans,
        max_depth,
        total_string_bytes,
    })
}

fn parse_item(
    data: &[u8],
    pos: usize,
    depth: u16,
    max_depth: &mut u16,
    total_string_bytes: &mut usize,
    spans: &mut Vec<BencodeSpan>,
) -> Result<usize, ScanError> {
    if pos >= data.len() {
        return Err(ScanError::UnexpectedEof);
    }
    if depth > *max_depth {
        *max_depth = depth;
    }
    if depth > 256 {
        return Err(ScanError::DepthOverflow);
    }
    match data[pos] {
        b'i' => {
            let mut end = pos + 1;
            while end < data.len() && data[end] != b'e' {
                end += 1;
            }
            if end >= data.len() {
                return Err(ScanError::UnexpectedEof);
            }
            let inner = &data[pos + 1..end];
            if inner.is_empty() {
                return Err(ScanError::InvalidInt);
            }
            let (digits, neg) = if inner[0] == b'-' {
                if inner.len() < 2 {
                    return Err(ScanError::InvalidInt);
                }
                (&inner[1..], true)
            } else {
                (inner, false)
            };
            if (digits.len() > 1 && digits[0] == b'0') || (neg && digits == b"0") {
                return Err(ScanError::InvalidInt);
            }
            if !digits.iter().all(|b| b.is_ascii_digit()) {
                return Err(ScanError::InvalidInt);
            }
            spans.push(BencodeSpan {
                kind: TokenKind::Int,
                depth,
                start: pos as u32,
                end: (end + 1) as u32,
            });
            Ok(end + 1)
        }
        b'l' => {
            spans.push(BencodeSpan {
                kind: TokenKind::ListStart,
                depth,
                start: pos as u32,
                end: (pos + 1) as u32,
            });
            let mut cur = pos + 1;
            while cur < data.len() && data[cur] != b'e' {
                cur = parse_item(data, cur, depth + 1, max_depth, total_string_bytes, spans)?;
            }
            if cur >= data.len() {
                return Err(ScanError::UnexpectedEof);
            }
            spans.push(BencodeSpan {
                kind: TokenKind::ContainerEnd,
                depth,
                start: cur as u32,
                end: (cur + 1) as u32,
            });
            Ok(cur + 1)
        }
        b'd' => {
            spans.push(BencodeSpan {
                kind: TokenKind::DictStart,
                depth,
                start: pos as u32,
                end: (pos + 1) as u32,
            });
            let mut cur = pos + 1;
            while cur < data.len() && data[cur] != b'e' {
                if !data[cur].is_ascii_digit() {
                    return Err(ScanError::NonStringDictKey);
                }
                cur = parse_item(data, cur, depth + 1, max_depth, total_string_bytes, spans)?;
                if cur >= data.len() || data[cur] == b'e' {
                    return Err(ScanError::OddDictElements);
                }
                cur = parse_item(data, cur, depth + 1, max_depth, total_string_bytes, spans)?;
            }
            if cur >= data.len() {
                return Err(ScanError::UnexpectedEof);
            }
            spans.push(BencodeSpan {
                kind: TokenKind::ContainerEnd,
                depth,
                start: cur as u32,
                end: (cur + 1) as u32,
            });
            Ok(cur + 1)
        }
        b'0'..=b'9' => {
            let mut colon = pos;
            while colon < data.len() && data[colon] != b':' {
                colon += 1;
            }
            if colon >= data.len() {
                return Err(ScanError::UnexpectedEof);
            }
            let len_bytes = &data[pos..colon];
            if len_bytes.len() > 1 && len_bytes[0] == b'0' {
                return Err(ScanError::InvalidLength);
            }
            let mut str_len = 0usize;
            for &b in len_bytes {
                if !b.is_ascii_digit() {
                    return Err(ScanError::InvalidLength);
                }
                str_len = str_len.checked_mul(10).and_then(|v| v.checked_add((b - b'0') as usize))
                    .ok_or(ScanError::InvalidLength)?;
            }
            let p_start = colon + 1;
            let p_end = p_start.checked_add(str_len).ok_or(ScanError::UnexpectedEof)?;
            if p_end > data.len() {
                return Err(ScanError::UnexpectedEof);
            }
            spans.push(BencodeSpan {
                kind: TokenKind::Bytes,
                depth,
                start: p_start as u32,
                end: p_end as u32,
            });
            *total_string_bytes += str_len;
            Ok(p_end)
        }
        _ => Err(ScanError::InvalidLength),
    }
}
