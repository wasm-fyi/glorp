extern crate alloc;

use alloc::string::String;
use alloc::vec::Vec;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TokenKind {
    // Keywords
    Type,
    Of,
    Let,
    Rec,
    In,
    Fun,
    Match,
    With,
    If,
    Then,
    Else,
    True,
    False,
    Not,
    // Literals & Identifiers
    Int(i32),
    LowerIdent(String),
    UpperIdent(String),
    TypeVar(String),
    // Punctuation & Operators
    LParen,
    RParen,
    Comma,
    Pipe,
    Arrow,
    Eq,
    Ne,
    Lt,
    Le,
    Gt,
    Ge,
    Plus,
    Minus,
    Star,
    Slash,
    Percent,
    AmpAmp,
    PipePipe,
    Underscore,
    SemiSemi,
    Eof,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Token {
    pub kind: TokenKind,
    pub pos: usize,
}

/// Wasm 3.0 relaxed-SIMD byte classifier used to accelerate whitespace / identifier
/// scanning across 16-byte chunks of Mini-ML source text.
/// Returns a 16-bit mask where bit i = 1 iff byte i is ASCII whitespace.
#[cfg(target_arch = "wasm32")]
#[inline(never)]
pub fn simd_classify_whitespace_16(chunk: &[u8; 16]) -> u16 {
    use core::arch::wasm32::*;
    unsafe {
        let v = v128_load(chunk.as_ptr() as *const v128);
        // Low-nibble LUT for whitespace chars: 0x09 (\t), 0x0a (\n), 0x0d (\r), 0x20 (' ')
        // We check high nibble == 0x00 or 0x20 via relaxed swizzle + relaxed laneselect.
        let low_nib = v128_and(v, u8x16_splat(0x0f));
        let high_nib = u8x16_shr(v, 4);

        // LUT for high_nib == 0: positions 9 (\t), 10 (\n), 13 (\r) -> 0xff
        let lut_ctrl = i8x16(0, 0, 0, 0, 0, 0, 0, 0, 0, -1, -1, 0, 0, -1, 0, 0);
        // LUT for high_nib == 2: position 0 (' ') -> 0xff
        let lut_space = i8x16(-1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);

        let is_ctrl = u8x16_eq(high_nib, u8x16_splat(0));
        let is_sp_hi = u8x16_eq(high_nib, u8x16_splat(2));

        let m_ctrl = v128_and(is_ctrl, i8x16_relaxed_swizzle(lut_ctrl, low_nib));
        let m_space = v128_and(is_sp_hi, i8x16_relaxed_swizzle(lut_space, low_nib));
        let combined = i8x16_relaxed_laneselect(m_ctrl, m_space, is_ctrl);
        u8x16_bitmask(combined)
    }
}

#[cfg(not(target_arch = "wasm32"))]
pub fn simd_classify_whitespace_16(chunk: &[u8; 16]) -> u16 {
    let mut mask = 0u16;
    for (i, &b) in chunk.iter().enumerate() {
        if b == b' ' || b == b'\t' || b == b'\n' || b == b'\r' {
            mask |= 1u16 << i;
        }
    }
    mask
}

/// Vectorized identifier character length scanner using relaxed-SIMD range masks.
#[cfg(target_arch = "wasm32")]
#[inline(never)]
pub fn simd_ident_prefix_len(bytes: &[u8]) -> usize {
    use core::arch::wasm32::*;
    let mut off = 0usize;
    while off + 16 <= bytes.len() {
        unsafe {
            let v = v128_load(bytes.as_ptr().add(off) as *const v128);
            let is_lo = v128_and(
                u8x16_ge(v, u8x16_splat(b'a')),
                u8x16_le(v, u8x16_splat(b'z')),
            );
            let is_hi = v128_and(
                u8x16_ge(v, u8x16_splat(b'A')),
                u8x16_le(v, u8x16_splat(b'Z')),
            );
            let is_dig = v128_and(
                u8x16_ge(v, u8x16_splat(b'0')),
                u8x16_le(v, u8x16_splat(b'9')),
            );
            let is_us = u8x16_eq(v, u8x16_splat(b'_'));
            let alpha = i8x16_relaxed_laneselect(is_lo, is_hi, is_lo);
            let alnum = i8x16_relaxed_laneselect(alpha, is_dig, alpha);
            let ident = i8x16_relaxed_laneselect(alnum, is_us, alnum);
            let mask = u8x16_bitmask(ident);
            let non_ident = (!mask) & 0xffff;
            if non_ident != 0 {
                return off + non_ident.trailing_zeros() as usize;
            }
        }
        off += 16;
    }
    while off < bytes.len() && is_ident_cont(bytes[off]) {
        off += 1;
    }
    off
}

#[cfg(not(target_arch = "wasm32"))]
pub fn simd_ident_prefix_len(bytes: &[u8]) -> usize {
    let mut off = 0;
    while off < bytes.len() && is_ident_cont(bytes[off]) {
        off += 1;
    }
    off
}

#[inline]
fn is_ident_cont(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_'
}

pub fn tokenize(src: &str) -> Result<Vec<Token>, String> {
    let bytes = src.as_bytes();
    let n = bytes.len();
    let mut i = 0usize;
    let mut out = Vec::with_capacity(n / 3 + 16);

    while i < n {
        // Fast skip whitespace using 16-byte relaxed-SIMD chunking
        while i + 16 <= n {
            let chunk: &[u8; 16] = bytes[i..i + 16].try_into().unwrap();
            let ws_mask = simd_classify_whitespace_16(chunk);
            let non_ws = (!ws_mask) & 0xffff;
            if non_ws == 0 {
                i += 16;
            } else {
                i += non_ws.trailing_zeros() as usize;
                break;
            }
        }
        while i < n && matches!(bytes[i], b' ' | b'\t' | b'\n' | b'\r') {
            i += 1;
        }
        if i >= n {
            break;
        }

        // Skip nested OCaml-style comments (* ... *)
        if i + 1 < n && bytes[i] == b'(' && bytes[i + 1] == b'*' {
            let mut depth = 1usize;
            i += 2;
            while i < n && depth > 0 {
                if i + 1 < n && bytes[i] == b'(' && bytes[i + 1] == b'*' {
                    depth += 1;
                    i += 2;
                } else if i + 1 < n && bytes[i] == b'*' && bytes[i + 1] == b')' {
                    depth -= 1;
                    i += 2;
                } else {
                    i += 1;
                }
            }
            continue;
        }

        let start = i;
        let b = bytes[i];

        // Type variable: 'a, 'b, ...
        if b == b'\'' && i + 1 < n && bytes[i + 1].is_ascii_lowercase() {
            i += 1;
            let len = simd_ident_prefix_len(&bytes[i..]);
            let name = String::from_utf8_lossy(&bytes[i..i + len]).into_owned();
            i += len;
            out.push(Token {
                kind: TokenKind::TypeVar(name),
                pos: start,
            });
            continue;
        }

        // Integer literal
        if b.is_ascii_digit() {
            let mut val: i32 = 0;
            while i < n && bytes[i].is_ascii_digit() {
                val = val.wrapping_mul(10).wrapping_add((bytes[i] - b'0') as i32);
                i += 1;
            }
            out.push(Token {
                kind: TokenKind::Int(val),
                pos: start,
            });
            continue;
        }

        // Identifiers, keywords, and constructors
        if b.is_ascii_alphabetic() || b == b'_' {
            let len = simd_ident_prefix_len(&bytes[i..]);
            let s = &src[i..i + len];
            i += len;
            let kind = match s {
                "_" => TokenKind::Underscore,
                "type" => TokenKind::Type,
                "of" => TokenKind::Of,
                "let" => TokenKind::Let,
                "rec" => TokenKind::Rec,
                "in" => TokenKind::In,
                "fun" => TokenKind::Fun,
                "match" => TokenKind::Match,
                "with" => TokenKind::With,
                "if" => TokenKind::If,
                "then" => TokenKind::Then,
                "else" => TokenKind::Else,
                "true" => TokenKind::True,
                "false" => TokenKind::False,
                "not" => TokenKind::Not,
                _ => {
                    if b.is_ascii_uppercase() {
                        TokenKind::UpperIdent(String::from(s))
                    } else {
                        TokenKind::LowerIdent(String::from(s))
                    }
                }
            };
            out.push(Token { kind, pos: start });
            continue;
        }

        // Two-character operators
        if i + 1 < n {
            let two = (b, bytes[i + 1]);
            let kind = match two {
                (b'-', b'>') => Some(TokenKind::Arrow),
                (b'<', b'>') | (b'!', b'=') => Some(TokenKind::Ne),
                (b'<', b'=') => Some(TokenKind::Le),
                (b'>', b'=') => Some(TokenKind::Ge),
                (b'&', b'&') => Some(TokenKind::AmpAmp),
                (b'|', b'|') => Some(TokenKind::PipePipe),
                (b';', b';') => Some(TokenKind::SemiSemi),
                _ => None,
            };
            if let Some(k) = kind {
                i += 2;
                out.push(Token { kind: k, pos: start });
                continue;
            }
        }

        // Single-character punctuation & operators
        let kind = match b {
            b'(' => TokenKind::LParen,
            b')' => TokenKind::RParen,
            b',' => TokenKind::Comma,
            b'|' => TokenKind::Pipe,
            b'=' => TokenKind::Eq,
            b'<' => TokenKind::Lt,
            b'>' => TokenKind::Gt,
            b'+' => TokenKind::Plus,
            b'-' => TokenKind::Minus,
            b'*' => TokenKind::Star,
            b'/' => TokenKind::Slash,
            b'%' => TokenKind::Percent,
            _ => return Err(alloc::format!("unexpected byte {} at {}", b, start)),
        };
        i += 1;
        out.push(Token { kind, pos: start });
    }

    out.push(Token {
        kind: TokenKind::Eof,
        pos: n,
    });
    Ok(out)
}
