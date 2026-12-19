use alloc::string::String;
use alloc::vec::Vec;
use memchr::memchr;

use crate::tokens::{Delimiter, LexResult, LitKind, Spacing, TokenTree};

#[inline]
fn is_ident_start(b: u8) -> bool {
    b.is_ascii_alphabetic() || b == b'_'
}

#[inline]
fn is_ident_cont(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_'
}

#[inline]
fn is_punct_char(b: u8) -> bool {
    matches!(
        b,
        b'!' | b'#' | b'$' | b'%' | b'&' | b'*' | b'+' | b',' | b'-' | b'.' | b'/'
            | b':' | b';' | b'<' | b'=' | b'>' | b'?' | b'@' | b'^' | b'|' | b'~'
    )
}

pub fn lex_token_trees(src: &str) -> LexResult {
    let bytes = src.as_bytes();
    let len = bytes.len();
    let mut pos = 0usize;

    let mut stack: Vec<(Delimiter, Vec<TokenTree>)> = Vec::new();
    let mut current: Vec<TokenTree> = Vec::new();
    let mut delim_errors = 0u32;
    let mut lex_errors = 0u32;
    let mut doc_comments = 0u32;

    while pos < len {
        let b = bytes[pos];
        if matches!(b, b' ' | b'\t' | b'\n' | b'\r') {
            pos += 1;
            continue;
        }

        // Line & nested block comments
        if b == b'/' && pos + 1 < len {
            if bytes[pos + 1] == b'/' {
                if pos + 2 < len && (bytes[pos + 2] == b'/' || bytes[pos + 2] == b'!') {
                    doc_comments += 1;
                }
                pos += 2;
                match memchr(b'\n', &bytes[pos..]) {
                    Some(off) => pos += off + 1,
                    None => pos = len,
                }
                continue;
            }
            if bytes[pos + 1] == b'*' {
                if pos + 2 < len && (bytes[pos + 2] == b'*' || bytes[pos + 2] == b'!') {
                    doc_comments += 1;
                }
                pos += 2;
                let mut depth = 1u32;
                while pos < len && depth > 0 {
                    if bytes[pos] == b'/' && pos + 1 < len && bytes[pos + 1] == b'*' {
                        depth += 1;
                        pos += 2;
                    } else if bytes[pos] == b'*' && pos + 1 < len && bytes[pos + 1] == b'/' {
                        depth -= 1;
                        pos += 2;
                    } else {
                        pos += 1;
                    }
                }
                if depth > 0 {
                    lex_errors += 1;
                }
                continue;
            }
        }

        // Delimiters
        if matches!(b, b'(' | b'[' | b'{') {
            let delim = match b {
                b'(' => Delimiter::Parenthesis,
                b'[' => Delimiter::Bracket,
                _ => Delimiter::Brace,
            };
            stack.push((delim, core::mem::take(&mut current)));
            pos += 1;
            continue;
        }
        if matches!(b, b')' | b']' | b'}') {
            let expected = match b {
                b')' => Delimiter::Parenthesis,
                b']' => Delimiter::Bracket,
                _ => Delimiter::Brace,
            };
            if let Some((open_d, parent)) = stack.pop() {
                let clean = open_d == expected;
                if !clean {
                    delim_errors += 1;
                }
                let inner = core::mem::replace(&mut current, parent);
                current.push(TokenTree::Group {
                    delimiter: open_d,
                    stream: inner,
                    closed_cleanly: clean,
                });
            } else {
                delim_errors += 1;
            }
            pos += 1;
            continue;
        }

        // Raw strings: r#"..."#, br##"..."##, cr#"..."#
        if let Some((lit, new_pos, ok)) = try_lex_raw_or_prefixed_string(bytes, pos) {
            if !ok {
                lex_errors += 1;
            }
            current.push(lit);
            pos = new_pos;
            continue;
        }

        // Raw identifiers: r#ident
        if b == b'r' && pos + 2 < len && bytes[pos + 1] == b'#' && is_ident_start(bytes[pos + 2]) {
            pos += 2;
            let start = pos;
            while pos < len && is_ident_cont(bytes[pos]) {
                pos += 1;
            }
            current.push(TokenTree::Ident {
                name: String::from(&src[start..pos]),
                is_raw: true,
            });
            continue;
        }

        // Normal strings: "..."
        if b == b'"' {
            let (text, new_pos, ok) = scan_quoted_string(bytes, pos + 1, b'"');
            if !ok {
                lex_errors += 1;
            }
            current.push(TokenTree::Literal {
                kind: LitKind::Str,
                text,
            });
            pos = new_pos;
            continue;
        }

        // Lifetime vs Char literal: 'a vs 'a' vs '\n' vs '\''
        if b == b'\'' {
            let (tt, new_pos, ok) = lex_lifetime_or_char(src, bytes, pos);
            if !ok {
                lex_errors += 1;
            }
            current.push(tt);
            pos = new_pos;
            continue;
        }

        // Numbers
        if b.is_ascii_digit() {
            let (text, kind, new_pos) = lex_number(src, bytes, pos);
            current.push(TokenTree::Literal { kind, text });
            pos = new_pos;
            continue;
        }

        // Identifiers
        if is_ident_start(b) {
            let start = pos;
            pos += 1;
            while pos < len && is_ident_cont(bytes[pos]) {
                pos += 1;
            }
            current.push(TokenTree::Ident {
                name: String::from(&src[start..pos]),
                is_raw: false,
            });
            continue;
        }

        // Punctuation (Joint when immediately followed by another punctuator, except delimiters)
        if is_punct_char(b) {
            let next_is_punct = pos + 1 < len && is_punct_char(bytes[pos + 1]) &&
                !(bytes[pos] == b'/' && (bytes[pos + 1] == b'/' || bytes[pos + 1] == b'*'));
            current.push(TokenTree::Punct {
                ch: b as char,
                spacing: if next_is_punct { Spacing::Joint } else { Spacing::Alone },
            });
            pos += 1;
            continue;
        }

        lex_errors += 1;
        pos += 1;
    }

    while let Some((open_d, mut parent)) = stack.pop() {
        delim_errors += 1;
        let inner = core::mem::take(&mut current);
        parent.push(TokenTree::Group {
            delimiter: open_d,
            stream: inner,
            closed_cleanly: false,
        });
        current = parent;
    }

    LexResult {
        tree: current,
        delim_errors,
        lex_errors,
        doc_comments,
    }
}

fn scan_quoted_string(bytes: &[u8], mut p: usize, quote: u8) -> (String, usize, bool) {
    let mut out = String::new();
    let len = bytes.len();
    while p < len {
        let c = bytes[p];
        if c == quote {
            return (out, p + 1, true);
        }
        if c == b'\\' && p + 1 < len {
            out.push('\\');
            out.push(bytes[p + 1] as char);
            p += 2;
            continue;
        }
        out.push(c as char);
        p += 1;
    }
    (out, p, false)
}

fn try_lex_raw_or_prefixed_string(bytes: &[u8], pos: usize) -> Option<(TokenTree, usize, bool)> {
    let len = bytes.len();
    let b = bytes[pos];

    // b'c' or b"..." or c"..."
    if (b == b'b' || b == b'c') && pos + 1 < len && bytes[pos + 1] == b'"' {
        let (text, np, ok) = scan_quoted_string(bytes, pos + 2, b'"');
        let kind = if b == b'b' { LitKind::ByteStr } else { LitKind::CStr };
        return Some((TokenTree::Literal { kind, text }, np, ok));
    }
    if b == b'b' && pos + 1 < len && bytes[pos + 1] == b'\'' {
        let (text, np, ok) = scan_quoted_string(bytes, pos + 2, b'\'');
        return Some((TokenTree::Literal { kind: LitKind::Byte, text }, np, ok));
    }

    // Raw string: r"...", r#"..."#, br#"..."#, cr#"..."#
    let (prefix_len, is_byte, is_c) = if b == b'r' {
        (1, false, false)
    } else if b == b'b' && pos + 1 < len && bytes[pos + 1] == b'r' {
        (2, true, false)
    } else if b == b'c' && pos + 1 < len && bytes[pos + 1] == b'r' {
        (2, false, true)
    } else {
        return None;
    };

    let mut p = pos + prefix_len;
    let mut hashes = 0u8;
    while p < len && bytes[p] == b'#' {
        hashes = hashes.saturating_add(1);
        p += 1;
    }
    if p >= len || bytes[p] != b'"' {
        return None;
    }
    p += 1;
    let content_start = p;
    let mut ok = false;
    while p < len {
        match memchr(b'"', &bytes[p..]) {
            Some(off) => {
                let qpos = p + off;
                let mut h = 0u8;
                let mut k = qpos + 1;
                while h < hashes && k < len && bytes[k] == b'#' {
                    h += 1;
                    k += 1;
                }
                if h == hashes {
                    let s = core::str::from_utf8(&bytes[content_start..qpos]).unwrap_or("");
                    let kind = if is_byte {
                        LitKind::RawByteStr(hashes)
                    } else if is_c {
                        LitKind::RawCStr(hashes)
                    } else {
                        LitKind::RawStr(hashes)
                    };
                    ok = true;
                    return Some((
                        TokenTree::Literal {
                            kind,
                            text: String::from(s),
                        },
                        k,
                        ok,
                    ));
                }
                p = qpos + 1;
            }
            None => {
                p = len;
                break;
            }
        }
    }
    let s = core::str::from_utf8(&bytes[content_start..len]).unwrap_or("");
    let kind = if is_byte {
        LitKind::RawByteStr(hashes)
    } else if is_c {
        LitKind::RawCStr(hashes)
    } else {
        LitKind::RawStr(hashes)
    };
    Some((
        TokenTree::Literal {
            kind,
            text: String::from(s),
        },
        len,
        ok,
    ))
}

fn lex_lifetime_or_char(src: &str, bytes: &[u8], pos: usize) -> (TokenTree, usize, bool) {
    let len = bytes.len();
    if pos + 1 >= len {
        return (
            TokenTree::Punct {
                ch: '\'',
                spacing: Spacing::Alone,
            },
            pos + 1,
            false,
        );
    }

    // Escaped char literal: '\n', '\'', '\x7f', '\u{1f980}'
    if bytes[pos + 1] == b'\\' {
        let mut p = pos + 2;
        if p < len {
            p += 1;
        }
        while p < len && bytes[p] != b'\'' && bytes[p] != b'\n' {
            p += 1;
        }
        let ok = p < len && bytes[p] == b'\'';
        let end = if ok { p + 1 } else { p };
        return (
            TokenTree::Literal {
                kind: LitKind::Char,
                text: String::from(&src[pos..end]),
            },
            end,
            ok,
        );
    }

    // Single-character literal: 'x'
    if pos + 2 < len && bytes[pos + 2] == b'\'' && bytes[pos + 1] != b'\'' {
        return (
            TokenTree::Literal {
                kind: LitKind::Char,
                text: String::from(&src[pos..pos + 3]),
            },
            pos + 3,
            true,
        );
    }

    // Lifetime or label: 'ident or '_
    if is_ident_start(bytes[pos + 1]) {
        let mut p = pos + 2;
        while p < len && is_ident_cont(bytes[p]) {
            p += 1;
        }
        // Check it's not a malformed multi-char literal ending with '
        if p < len && bytes[p] == b'\'' {
            return (
                TokenTree::Literal {
                    kind: LitKind::Char,
                    text: String::from(&src[pos..p + 1]),
                },
                p + 1,
                false,
            );
        }
        return (
            TokenTree::Lifetime {
                name: String::from(&src[pos + 1..p]),
            },
            p,
            true,
        );
    }

    (
        TokenTree::Punct {
            ch: '\'',
            spacing: Spacing::Alone,
        },
        pos + 1,
        false,
    )
}

fn lex_number(src: &str, bytes: &[u8], pos: usize) -> (String, LitKind, usize) {
    let len = bytes.len();
    let mut p = pos;
    let mut is_float = false;

    if bytes[p] == b'0' && p + 1 < len && matches!(bytes[p + 1], b'x' | b'X' | b'o' | b'O' | b'b' | b'B') {
        p += 2;
        while p < len && (bytes[p].is_ascii_hexdigit() || bytes[p] == b'_') {
            p += 1;
        }
    } else {
        while p < len && (bytes[p].is_ascii_digit() || bytes[p] == b'_') {
            p += 1;
        }
        // Distinguish `tuple.0` / `0..10` from float `0.5`
        if p < len && bytes[p] == b'.' && p + 1 < len && bytes[p + 1] != b'.' && !is_ident_start(bytes[p + 1]) {
            is_float = true;
            p += 1;
            while p < len && (bytes[p].is_ascii_digit() || bytes[p] == b'_') {
                p += 1;
            }
        }
        if p < len && (bytes[p] == b'e' || bytes[p] == b'E') {
            is_float = true;
            p += 1;
            if p < len && (bytes[p] == b'+' || bytes[p] == b'-') {
                p += 1;
            }
            while p < len && (bytes[p].is_ascii_digit() || bytes[p] == b'_') {
                p += 1;
            }
        }
    }

    // Type suffix (u32, usize, f64, etc.)
    if p < len && is_ident_start(bytes[p]) {
        if bytes[p] == b'f' {
            is_float = true;
        }
        while p < len && is_ident_cont(bytes[p]) {
            p += 1;
        }
    }

    let kind = if is_float { LitKind::Float } else { LitKind::Int };
    (String::from(&src[pos..p]), kind, p)
}
