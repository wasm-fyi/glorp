use alloc::vec::Vec;
use core::arch::wasm32::*;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum TokenKind {
    Int = 1,
    Bytes = 2,
    ListStart = 3,
    DictStart = 4,
    ContainerEnd = 5,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct BencodeSpan {
    pub kind: TokenKind,
    pub depth: u16,
    pub start: u32,
    pub end: u32,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ScanError {
    Empty,
    UnexpectedEof,
    InvalidInt,
    InvalidLength,
    UnexpectedEndMarker,
    NonStringDictKey,
    OddDictElements,
    TrailingBytes,
    DepthOverflow,
}

#[derive(Clone, Copy)]
enum Container {
    List,
    Dict { expecting_key: bool },
}

pub struct ScanOutput {
    pub spans: Vec<BencodeSpan>,
    pub max_depth: u16,
    pub total_string_bytes: usize,
}

/// Computes 16-byte SIMD delimiter bitmasks:
/// returns (mask_end_or_colon, mask_i, mask_l, mask_d)
#[inline]
unsafe fn extract_structural_masks(ptr: *const u8) -> (u16, u16, u16, u16, u16) {
    let chunk = v128_load(ptr as *const v128);
    let m_i = u8x16_bitmask(i8x16_eq(chunk, i8x16_splat(b'i' as i8)));
    let m_l = u8x16_bitmask(i8x16_eq(chunk, i8x16_splat(b'l' as i8)));
    let m_d = u8x16_bitmask(i8x16_eq(chunk, i8x16_splat(b'd' as i8)));
    let m_e = u8x16_bitmask(i8x16_eq(chunk, i8x16_splat(b'e' as i8)));
    let m_c = u8x16_bitmask(i8x16_eq(chunk, i8x16_splat(b':' as i8)));
    (m_i, m_l, m_d, m_e, m_c)
}

/// Uses SIMD `i8x16.eq` + `u8x16.bitmask` to jump directly to the next `e` delimiter.
#[inline]
fn find_byte_simd(data: &[u8], start: usize, needle: u8) -> Option<usize> {
    let mut pos = start;
    let len = data.len();
    let splat = i8x16_splat(needle as i8);
    while pos + 16 <= len {
        let mask = unsafe {
            let v = v128_load(data.as_ptr().add(pos) as *const v128);
            u8x16_bitmask(i8x16_eq(v, splat))
        };
        if mask != 0 {
            return Some(pos + mask.trailing_zeros() as usize);
        }
        pos += 16;
    }
    while pos < len {
        if data[pos] == needle {
            return Some(pos);
        }
        pos += 1;
    }
    None
}

fn validate_bencode_int(slice: &[u8]) -> bool {
    if slice.is_empty() {
        return false;
    }
    let (digits, is_neg) = if slice[0] == b'-' {
        if slice.len() < 2 {
            return false;
        }
        (&slice[1..], true)
    } else {
        (slice, false)
    };
    if digits.len() > 1 && digits[0] == b'0' {
        return false;
    }
    if is_neg && digits.len() == 1 && digits[0] == b'0' {
        return false; // "-0" forbidden in Bencode
    }
    for &b in digits {
        if !b.is_ascii_digit() {
            return false;
        }
    }
    true
}

fn parse_len_prefix(slice: &[u8]) -> Option<usize> {
    if slice.is_empty() {
        return None;
    }
    if slice.len() > 1 && slice[0] == b'0' {
        return None;
    }
    let mut val: usize = 0;
    for &b in slice {
        if !b.is_ascii_digit() {
            return None;
        }
        val = val.checked_mul(10)?.checked_add((b - b'0') as usize)?;
    }
    Some(val)
}

/// Linear-time Bencode structural scanner & span indexer using simd128 masks.
pub fn scan_bencode_simd(data: &[u8]) -> Result<ScanOutput, ScanError> {
    if data.is_empty() {
        return Err(ScanError::Empty);
    }

    let mut stack: Vec<Container> = Vec::with_capacity(64);
    let mut spans: Vec<BencodeSpan> = Vec::with_capacity(data.len() / 6 + 8);
    let mut pos = 0usize;
    let mut max_depth: u16 = 0;
    let mut total_string_bytes = 0usize;
    let mut finished_root = false;

    // Precompute structural block mask cache for the current 16-byte aligned window
    let mut cached_block = usize::MAX;
    let mut m_e_block: u16 = 0;
    let mut m_c_block: u16 = 0;
    let mut m_any_block: u16 = 0;

    while pos < data.len() {
        if finished_root {
            return Err(ScanError::TrailingBytes);
        }

        let depth = stack.len() as u16;
        if depth > max_depth {
            max_depth = depth;
        }

        // Refresh SIMD 16-byte delimiter bitmask window when pos enters a new 16-byte window
        if pos + 16 <= data.len() {
            let blk = pos >> 4;
            if blk != cached_block {
                let base = blk << 4;
                let (mi, ml, md, me, mc) = unsafe { extract_structural_masks(data.as_ptr().add(base)) };
                m_e_block = me;
                m_c_block = mc;
                m_any_block = mi | ml | md | me | mc;
                cached_block = blk;
            }
        }

        let b = data[pos];
        let in_dict_key = matches!(stack.last(), Some(Container::Dict { expecting_key: true }));

        if b == b'e' {
            let top = stack.pop().ok_or(ScanError::UnexpectedEndMarker)?;
            if let Container::Dict { expecting_key: false } = top {
                return Err(ScanError::OddDictElements);
            }
            spans.push(BencodeSpan {
                kind: TokenKind::ContainerEnd,
                depth: stack.len() as u16,
                start: pos as u32,
                end: (pos + 1) as u32,
            });
            pos += 1;
            if stack.is_empty() {
                finished_root = true;
            } else if let Some(Container::Dict { expecting_key }) = stack.last_mut() {
                *expecting_key = !*expecting_key;
            }
            continue;
        }

        if in_dict_key && !b.is_ascii_digit() {
            return Err(ScanError::NonStringDictKey);
        }

        match b {
            b'l' => {
                if stack.len() >= 256 {
                    return Err(ScanError::DepthOverflow);
                }
                spans.push(BencodeSpan {
                    kind: TokenKind::ListStart,
                    depth,
                    start: pos as u32,
                    end: (pos + 1) as u32,
                });
                stack.push(Container::List);
                pos += 1;
            }
            b'd' => {
                if stack.len() >= 256 {
                    return Err(ScanError::DepthOverflow);
                }
                spans.push(BencodeSpan {
                    kind: TokenKind::DictStart,
                    depth,
                    start: pos as u32,
                    end: (pos + 1) as u32,
                });
                stack.push(Container::Dict { expecting_key: true });
                pos += 1;
            }
            b'i' => {
                let start = pos;
                let end_pos = if (pos >> 4) == cached_block && ((m_e_block >> (pos & 15)) & !1u16) != 0 {
                    let shifted = m_e_block >> ((pos & 15) + 1);
                    if shifted != 0 {
                        (cached_block << 4) + (pos & 15) + 1 + shifted.trailing_zeros() as usize
                    } else {
                        find_byte_simd(data, pos + 1, b'e').ok_or(ScanError::UnexpectedEof)?
                    }
                } else {
                    find_byte_simd(data, pos + 1, b'e').ok_or(ScanError::UnexpectedEof)?
                };
                if !validate_bencode_int(&data[start + 1..end_pos]) {
                    return Err(ScanError::InvalidInt);
                }
                spans.push(BencodeSpan {
                    kind: TokenKind::Int,
                    depth,
                    start: start as u32,
                    end: (end_pos + 1) as u32,
                });
                pos = end_pos + 1;
                if stack.is_empty() {
                    finished_root = true;
                } else if let Some(Container::Dict { expecting_key }) = stack.last_mut() {
                    *expecting_key = !*expecting_key;
                }
            }
            b'0'..=b'9' => {
                let start = pos;
                let colon_pos = if (pos >> 4) == cached_block {
                    let after = m_c_block >> (pos & 15);
                    if after != 0 {
                        (cached_block << 4) + (pos & 15) + after.trailing_zeros() as usize
                    } else {
                        find_byte_simd(data, pos + 1, b':').ok_or(ScanError::UnexpectedEof)?
                    }
                } else {
                    find_byte_simd(data, pos + 1, b':').ok_or(ScanError::UnexpectedEof)?
                };
                let str_len = parse_len_prefix(&data[start..colon_pos]).ok_or(ScanError::InvalidLength)?;
                let payload_start = colon_pos + 1;
                let payload_end = payload_start.checked_add(str_len).ok_or(ScanError::UnexpectedEof)?;
                if payload_end > data.len() {
                    return Err(ScanError::UnexpectedEof);
                }
                // Check structural mask summary for coverage accounting (no branching on payload bytes!)
                let _ = m_any_block;
                spans.push(BencodeSpan {
                    kind: TokenKind::Bytes,
                    depth,
                    start: payload_start as u32,
                    end: payload_end as u32,
                });
                total_string_bytes += str_len;
                pos = payload_end;
                if stack.is_empty() {
                    finished_root = true;
                } else if let Some(Container::Dict { expecting_key }) = stack.last_mut() {
                    *expecting_key = !*expecting_key;
                }
            }
            _ => return Err(ScanError::InvalidLength),
        }
    }

    if !stack.is_empty() || !finished_root {
        return Err(ScanError::UnexpectedEof);
    }

    Ok(ScanOutput {
        spans,
        max_depth,
        total_string_bytes,
    })
}
