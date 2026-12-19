use alloc::string::String;
use alloc::vec::Vec;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Tok {
    Module,
    Type,
    Sig,
    End,
    Struct,
    Functor,
    With,
    Val,
    Let,
    In,
    Fun,
    If,
    Then,
    Else,
    IntKw,
    BoolKw,
    StrKw,
    UnitKw,
    True,
    False,
    Arrow,       // ->
    ColonEq,     // :=
    Colon,       // :
    Eq,          // =
    Dot,         // .
    Comma,       // ,
    Star,        // *
    Plus,        // +
    Semi,        // ;
    LParen,      // (
    RParen,      // )
    Tick,        // '
    Ident(String),
    Upper(String),
    IntLit(i64),
    Eof,
}

pub fn tokenize(src: &str) -> Vec<Tok> {
    let bytes = src.as_bytes();
    let mut i = 0;
    let mut out = Vec::new();
    while i < bytes.len() {
        let b = bytes[i];
        if b == b' ' || b == b'\t' || b == b'\n' || b == b'\r' {
            i += 1;
            continue;
        }
        // ML comment (* ... *)
        if b == b'(' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
            i += 2;
            let mut depth = 1;
            while i < bytes.len() && depth > 0 {
                if bytes[i] == b'(' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
                    depth += 1;
                    i += 2;
                } else if bytes[i] == b'*' && i + 1 < bytes.len() && bytes[i + 1] == b')' {
                    depth -= 1;
                    i += 2;
                } else {
                    i += 1;
                }
            }
            continue;
        }
        if b == b'-' && i + 1 < bytes.len() && bytes[i + 1] == b'>' {
            out.push(Tok::Arrow);
            i += 2;
            continue;
        }
        if b == b':' && i + 1 < bytes.len() && bytes[i + 1] == b'=' {
            out.push(Tok::ColonEq);
            i += 2;
            continue;
        }
        match b {
            b':' => { out.push(Tok::Colon); i += 1; continue; }
            b'=' => { out.push(Tok::Eq); i += 1; continue; }
            b'.' => { out.push(Tok::Dot); i += 1; continue; }
            b',' => { out.push(Tok::Comma); i += 1; continue; }
            b'*' => { out.push(Tok::Star); i += 1; continue; }
            b'+' => { out.push(Tok::Plus); i += 1; continue; }
            b';' => { out.push(Tok::Semi); i += 1; continue; }
            b'(' => { out.push(Tok::LParen); i += 1; continue; }
            b')' => { out.push(Tok::RParen); i += 1; continue; }
            b'\'' => { out.push(Tok::Tick); i += 1; continue; }
            _ => {}
        }
        if b.is_ascii_digit() {
            let start = i;
            while i < bytes.len() && bytes[i].is_ascii_digit() {
                i += 1;
            }
            let mut val: i64 = 0;
            for &ch in &bytes[start..i] {
                val = val.wrapping_mul(10).wrapping_add((ch - b'0') as i64);
            }
            out.push(Tok::IntLit(val));
            continue;
        }
        if b.is_ascii_alphabetic() || b == b'_' {
            let start = i;
            while i < bytes.len() && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'_' || bytes[i] == b'\'') {
                i += 1;
            }
            let s = core::str::from_utf8(&bytes[start..i]).unwrap_or("");
            let tok = match s {
                "module" => Tok::Module,
                "type" => Tok::Type,
                "sig" => Tok::Sig,
                "end" => Tok::End,
                "struct" => Tok::Struct,
                "functor" => Tok::Functor,
                "with" => Tok::With,
                "val" => Tok::Val,
                "let" => Tok::Let,
                "in" => Tok::In,
                "fun" => Tok::Fun,
                "if" => Tok::If,
                "then" => Tok::Then,
                "else" => Tok::Else,
                "int" => Tok::IntKw,
                "bool" => Tok::BoolKw,
                "string" => Tok::StrKw,
                "unit" => Tok::UnitKw,
                "true" => Tok::True,
                "false" => Tok::False,
                _ => {
                    if bytes[start].is_ascii_uppercase() {
                        Tok::Upper(String::from(s))
                    } else {
                        Tok::Ident(String::from(s))
                    }
                }
            };
            out.push(tok);
            continue;
        }
        i += 1;
    }
    out.push(Tok::Eof);
    out
}
