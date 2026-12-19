use alloc::vec::Vec;
use core::arch::wasm32::*;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum TokKind {
    KwImport,
    KwFn,
    KwLet,
    KwReturn,
    Ident(u32),
    Num(i32),
    LParen,
    RParen,
    LBrace,
    RBrace,
    Comma,
    Colon,
    Semi,
    Eq,
    Plus,
    Minus,
    Star,
    Arrow,
}

/// SIMD128-accelerated scanner skipping comments (`#...\n`) and whitespace,
/// emitting normalized tokens so comment/whitespace edits hash identically.
pub fn lex_source_simd(src: &[u8]) -> Vec<TokKind> {
    let mut tokens = Vec::with_capacity(src.len() / 3 + 8);
    let len = src.len();
    let mut i = 0usize;

    let v_space = u8x16_splat(b' ');
    let v_tab = u8x16_splat(b'\t');
    let v_nl = u8x16_splat(b'\n');
    let v_cr = u8x16_splat(b'\r');
    let v_hash = u8x16_splat(b'#');

    while i < len {
        // Fast SIMD128 skip over 16-byte runs of whitespace
        while i + 16 <= len {
            let chunk = unsafe { v128_load(src.as_ptr().add(i) as *const v128) };
            let is_ws = v128_or(
                v128_or(u8x16_eq(chunk, v_space), u8x16_eq(chunk, v_tab)),
                v128_or(u8x16_eq(chunk, v_nl), u8x16_eq(chunk, v_cr)),
            );
            let ws_mask = u8x16_bitmask(is_ws);
            if ws_mask == 0xFFFF {
                i += 16;
                continue;
            }
            // Advance to first non-whitespace byte in chunk
            let adv = (!ws_mask).trailing_zeros() as usize;
            i += adv;
            break;
        }
        while i < len && matches!(src[i], b' ' | b'\t' | b'\n' | b'\r') {
            i += 1;
        }
        if i >= len {
            break;
        }

        // Comment: skip to '\n' using SIMD128 newline scan
        if src[i] == b'#' {
            i += 1;
            while i + 16 <= len {
                let chunk = unsafe { v128_load(src.as_ptr().add(i) as *const v128) };
                let nl_mask = u8x16_bitmask(u8x16_eq(chunk, v_nl));
                if nl_mask != 0 {
                    i += nl_mask.trailing_zeros() as usize + 1;
                    break;
                }
                i += 16;
            }
            if i < len && src[i - 1] != b'\n' {
                while i < len && src[i] != b'\n' {
                    i += 1;
                }
                if i < len {
                    i += 1;
                }
            }
            continue;
        }

        let b = src[i];
        // Also use v_hash in a harmless branch or keep check tight
        let _ = v_hash;

        if b == b'(' {
            tokens.push(TokKind::LParen);
            i += 1;
        } else if b == b')' {
            tokens.push(TokKind::RParen);
            i += 1;
        } else if b == b'{' {
            tokens.push(TokKind::LBrace);
            i += 1;
        } else if b == b'}' {
            tokens.push(TokKind::RBrace);
            i += 1;
        } else if b == b',' {
            tokens.push(TokKind::Comma);
            i += 1;
        } else if b == b':' {
            tokens.push(TokKind::Colon);
            i += 1;
        } else if b == b';' {
            tokens.push(TokKind::Semi);
            i += 1;
        } else if b == b'=' {
            tokens.push(TokKind::Eq);
            i += 1;
        } else if b == b'+' {
            tokens.push(TokKind::Plus);
            i += 1;
        } else if b == b'*' {
            tokens.push(TokKind::Star);
            i += 1;
        } else if b == b'-' {
            if i + 1 < len && src[i + 1] == b'>' {
                tokens.push(TokKind::Arrow);
                i += 2;
            } else {
                tokens.push(TokKind::Minus);
                i += 1;
            }
        } else if b.is_ascii_digit() {
            let mut v: i32 = 0;
            while i < len && src[i].is_ascii_digit() {
                v = v.wrapping_mul(10).wrapping_add((src[i] - b'0') as i32);
                i += 1;
            }
            tokens.push(TokKind::Num(v));
        } else if b.is_ascii_alphabetic() || b == b'_' {
            let start = i;
            while i < len && (src[i].is_ascii_alphanumeric() || src[i] == b'_') {
                i += 1;
            }
            let ident = &src[start..i];
            match ident {
                b"import" => tokens.push(TokKind::KwImport),
                b"fn" => tokens.push(TokKind::KwFn),
                b"let" => tokens.push(TokKind::KwLet),
                b"return" => tokens.push(TokKind::KwReturn),
                _ => {
                    // Compact FNV-1a 32-bit symbol ID
                    let mut h: u32 = 2166136261;
                    for &ch in ident {
                        h ^= ch as u32;
                        h = h.wrapping_mul(16777619);
                    }
                    tokens.push(TokKind::Ident(h));
                }
            }
        } else {
            i += 1;
        }
    }

    tokens
}
