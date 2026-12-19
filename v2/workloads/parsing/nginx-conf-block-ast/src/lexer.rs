use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ArgQuote {
    Bare,
    Single,
    Double,
}

#[derive(Clone, Debug)]
pub enum InterpPart {
    Lit(String),
    Var(String),
}

#[derive(Clone, Debug)]
pub struct ArgToken {
    pub raw: String,
    pub quote: ArgQuote,
    pub parts: SmallVec<[InterpPart; 4]>,
}

#[derive(Clone, Debug)]
pub enum Token {
    LBrace,
    RBrace,
    Semicolon,
    Arg(ArgToken),
}

fn split_interpolations(s: &str) -> SmallVec<[InterpPart; 4]> {
    let mut parts = SmallVec::new();
    let bytes = s.as_bytes();
    let mut i = 0usize;
    let mut lit_start = 0usize;

    while i < bytes.len() {
        if bytes[i] == b'$' && i + 1 < bytes.len() {
            let mut var_start = i + 1;
            let mut var_end = var_start;
            let braced = bytes[var_start] == b'{';
            if braced {
                var_start += 1;
                var_end = var_start;
                while var_end < bytes.len() && bytes[var_end] != b'}' {
                    var_end += 1;
                }
            } else {
                while var_end < bytes.len()
                    && (bytes[var_end].is_ascii_alphanumeric() || bytes[var_end] == b'_')
                {
                    var_end += 1;
                }
            }
            if var_end > var_start {
                if i > lit_start {
                    parts.push(InterpPart::Lit(s[lit_start..i].to_string()));
                }
                parts.push(InterpPart::Var(s[var_start..var_end].to_string()));
                i = if braced && var_end < bytes.len() {
                    var_end + 1
                } else {
                    var_end
                };
                lit_start = i;
                continue;
            }
        }
        i += 1;
    }
    if lit_start < bytes.len() || parts.is_empty() {
        parts.push(InterpPart::Lit(s[lit_start..].to_string()));
    }
    parts
}

pub fn lex_nginx(src: &str) -> Result<Vec<Token>, &'static str> {
    let bytes = src.as_bytes();
    let n = bytes.len();
    let mut tokens = Vec::with_capacity(256);
    let mut i = 0usize;

    while i < n {
        let b = bytes[i];
        if b.is_ascii_whitespace() {
            i += 1;
            continue;
        }
        if b == b'#' {
            while i < n && bytes[i] != b'\n' {
                i += 1;
            }
            continue;
        }
        if b == b'{' {
            tokens.push(Token::LBrace);
            i += 1;
            continue;
        }
        if b == b'}' {
            tokens.push(Token::RBrace);
            i += 1;
            continue;
        }
        if b == b';' {
            tokens.push(Token::Semicolon);
            i += 1;
            continue;
        }
        if b == b'"' || b == b'\'' {
            let q = b;
            let quote = if q == b'"' { ArgQuote::Double } else { ArgQuote::Single };
            i += 1;
            let mut buf = String::new();
            let mut closed = false;
            while i < n {
                let c = bytes[i];
                if c == b'\\' && i + 1 < n {
                    let nxt = bytes[i + 1];
                    match nxt {
                        b'n' => buf.push('\n'),
                        b't' => buf.push('\t'),
                        b'r' => buf.push('\r'),
                        _ => buf.push(nxt as char),
                    }
                    i += 2;
                    continue;
                }
                if c == q {
                    closed = true;
                    i += 1;
                    break;
                }
                buf.push(c as char);
                i += 1;
            }
            if !closed {
                return Err("unterminated quoted string");
            }
            let parts = if quote == ArgQuote::Double {
                split_interpolations(&buf)
            } else {
                let mut p = SmallVec::new();
                p.push(InterpPart::Lit(buf.clone()));
                p
            };
            tokens.push(Token::Arg(ArgToken { raw: buf, quote, parts }));
            continue;
        }

        // Bare word / regex / variable token
        let mut buf = String::new();
        while i < n {
            let c = bytes[i];
            if c.is_ascii_whitespace() || c == b';' || c == b'{' || c == b'}' || c == b'#' {
                break;
            }
            if c == b'\\' && i + 1 < n {
                buf.push(c as char);
                buf.push(bytes[i + 1] as char);
                i += 2;
                continue;
            }
            buf.push(c as char);
            i += 1;
        }
        let parts = split_interpolations(&buf);
        tokens.push(Token::Arg(ArgToken {
            raw: buf,
            quote: ArgQuote::Bare,
            parts,
        }));
    }

    Ok(tokens)
}
