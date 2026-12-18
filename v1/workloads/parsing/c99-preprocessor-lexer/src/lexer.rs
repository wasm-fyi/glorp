use bitflags::bitflags;
use crate::intern::{Interner, SymId, SYM_NONE};

bitflags! {
    #[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
    pub struct TokFlags: u8 {
        const BOL           = 0b0000_0001; // First token on a logical line
        const LEADING_SPACE = 0b0000_0010; // Preceded by whitespace or comment
        const NO_EXPAND     = 0b0000_0100; // Permanently painted blue (non-expandable)
        const GENERATED     = 0b0000_1000; // Produced by # or ## or builtin macro
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum TokKind {
    Eof = 0,
    Ident,
    IntLit,
    FloatLit,
    CharLit,
    StrLit,
    // Keywords (assigned during C phase, or classified from Ident)
    KwAuto,
    KwBreak,
    KwCase,
    KwChar,
    KwConst,
    KwContinue,
    KwDefault,
    KwDo,
    KwDouble,
    KwElse,
    KwEnum,
    KwExtern,
    KwFloat,
    KwFor,
    KwGoto,
    KwIf,
    KwInline,
    KwInt,
    KwLong,
    KwRegister,
    KwRestrict,
    KwReturn,
    KwShort,
    KwSigned,
    KwSizeof,
    KwStatic,
    KwStruct,
    KwSwitch,
    KwTypedef,
    KwUnion,
    KwUnsigned,
    KwVoid,
    KwVolatile,
    KwWhile,
    KwBool,
    KwStaticAssert,
    // Punctuators
    LParen,
    RParen,
    LBracket,
    RBracket,
    LBrace,
    RBrace,
    Dot,
    Arrow,
    Ellipsis,
    PlusPlus,
    MinusMinus,
    Amp,
    Star,
    Plus,
    Minus,
    Tilde,
    Bang,
    Slash,
    Percent,
    Shl,
    Shr,
    Lt,
    Gt,
    Le,
    Ge,
    EqEq,
    NotEq,
    Caret,
    Pipe,
    AndAnd,
    OrOr,
    Question,
    Colon,
    Semi,
    Comma,
    Hash,
    HashHash,
    Eq,
    StarEq,
    SlashEq,
    PercentEq,
    PlusEq,
    MinusEq,
    ShlEq,
    ShrEq,
    AmpEq,
    CaretEq,
    PipeEq,
}

#[derive(Clone, Copy, Debug)]
pub struct Token {
    pub kind: TokKind,
    pub flags: TokFlags,
    pub line: u32,
    pub sym: SymId,
    pub int_val: i64,
}

impl Token {
    pub const EOF: Token = Token {
        kind: TokKind::Eof,
        flags: TokFlags::empty(),
        line: 0,
        sym: SYM_NONE,
        int_val: 0,
    };

    #[inline]
    pub fn is_bol(&self) -> bool {
        self.flags.contains(TokFlags::BOL)
    }

    #[inline]
    pub fn has_space(&self) -> bool {
        self.flags.contains(TokFlags::LEADING_SPACE)
    }
}

pub fn classify_keyword(bytes: &[u8]) -> TokKind {
    match bytes {
        b"auto" => TokKind::KwAuto,
        b"break" => TokKind::KwBreak,
        b"case" => TokKind::KwCase,
        b"char" => TokKind::KwChar,
        b"const" => TokKind::KwConst,
        b"continue" => TokKind::KwContinue,
        b"default" => TokKind::KwDefault,
        b"do" => TokKind::KwDo,
        b"double" => TokKind::KwDouble,
        b"else" => TokKind::KwElse,
        b"enum" => TokKind::KwEnum,
        b"extern" => TokKind::KwExtern,
        b"float" => TokKind::KwFloat,
        b"for" => TokKind::KwFor,
        b"goto" => TokKind::KwGoto,
        b"if" => TokKind::KwIf,
        b"inline" => TokKind::KwInline,
        b"int" => TokKind::KwInt,
        b"long" => TokKind::KwLong,
        b"register" => TokKind::KwRegister,
        b"restrict" => TokKind::KwRestrict,
        b"return" => TokKind::KwReturn,
        b"short" => TokKind::KwShort,
        b"signed" => TokKind::KwSigned,
        b"sizeof" => TokKind::KwSizeof,
        b"static" => TokKind::KwStatic,
        b"struct" => TokKind::KwStruct,
        b"switch" => TokKind::KwSwitch,
        b"typedef" => TokKind::KwTypedef,
        b"union" => TokKind::KwUnion,
        b"unsigned" => TokKind::KwUnsigned,
        b"void" => TokKind::KwVoid,
        b"volatile" => TokKind::KwVolatile,
        b"while" => TokKind::KwWhile,
        b"_Bool" => TokKind::KwBool,
        b"_Static_assert" => TokKind::KwStaticAssert,
        _ => TokKind::Ident,
    }
}

pub fn punct_text(kind: TokKind) -> &'static [u8] {
    match kind {
        TokKind::LParen => b"(",
        TokKind::RParen => b")",
        TokKind::LBracket => b"[",
        TokKind::RBracket => b"]",
        TokKind::LBrace => b"{",
        TokKind::RBrace => b"}",
        TokKind::Dot => b".",
        TokKind::Arrow => b"->",
        TokKind::Ellipsis => b"...",
        TokKind::PlusPlus => b"++",
        TokKind::MinusMinus => b"--",
        TokKind::Amp => b"&",
        TokKind::Star => b"*",
        TokKind::Plus => b"+",
        TokKind::Minus => b"-",
        TokKind::Tilde => b"~",
        TokKind::Bang => b"!",
        TokKind::Slash => b"/",
        TokKind::Percent => b"%",
        TokKind::Shl => b"<<",
        TokKind::Shr => b">>",
        TokKind::Lt => b"<",
        TokKind::Gt => b">",
        TokKind::Le => b"<=",
        TokKind::Ge => b">=",
        TokKind::EqEq => b"==",
        TokKind::NotEq => b"!=",
        TokKind::Caret => b"^",
        TokKind::Pipe => b"|",
        TokKind::AndAnd => b"&&",
        TokKind::OrOr => b"||",
        TokKind::Question => b"?",
        TokKind::Colon => b":",
        TokKind::Semi => b";",
        TokKind::Comma => b",",
        TokKind::Hash => b"#",
        TokKind::HashHash => b"##",
        TokKind::Eq => b"=",
        TokKind::StarEq => b"*=",
        TokKind::SlashEq => b"/=",
        TokKind::PercentEq => b"%=",
        TokKind::PlusEq => b"+=",
        TokKind::MinusEq => b"-=",
        TokKind::ShlEq => b"<<=",
        TokKind::ShrEq => b">>=",
        TokKind::AmpEq => b"&=",
        TokKind::CaretEq => b"^=",
        TokKind::PipeEq => b"|=",
        _ => b"",
    }
}

pub fn parse_c_int(bytes: &[u8]) -> i64 {
    if bytes.is_empty() {
        return 0;
    }
    let mut i = 0usize;
    let base: u64 = if bytes.len() >= 2 && bytes[0] == b'0' && (bytes[1] == b'x' || bytes[1] == b'X') {
        i = 2;
        16
    } else if bytes.len() >= 2 && bytes[0] == b'0' && (bytes[1] == b'b' || bytes[1] == b'B') {
        i = 2;
        2
    } else if bytes[0] == b'0' && bytes.len() > 1 {
        i = 1;
        8
    } else {
        10
    };
    let mut val: u64 = 0;
    while i < bytes.len() {
        let c = bytes[i];
        let d = match c {
            b'0'..=b'9' => (c - b'0') as u64,
            b'a'..=b'f' => (c - b'a' + 10) as u64,
            b'A'..=b'F' => (c - b'A' + 10) as u64,
            b'u' | b'U' | b'l' | b'L' => break,
            _ => break,
        };
        if d >= base {
            break;
        }
        val = val.wrapping_mul(base).wrapping_add(d);
        i += 1;
    }
    val as i64
}

#[inline]
fn is_ident_start(c: u8) -> bool {
    c.is_ascii_alphabetic() || c == b'_'
}

#[inline]
fn is_ident_cont(c: u8) -> bool {
    c.is_ascii_alphanumeric() || c == b'_'
}

/// Phase 1-3 C99 Preprocessor Lexer (with backslash-newline line splicing & comment stripping)
pub struct Lexer<'a> {
    src: &'a [u8],
    pos: usize,
    line: u32,
    at_bol: bool,
}

impl<'a> Lexer<'a> {
    pub fn new(src: &'a [u8]) -> Self {
        Self {
            src,
            pos: 0,
            line: 1,
            at_bol: true,
        }
    }

    fn peek(&self) -> Option<u8> {
        let mut p = self.pos;
        while p + 1 < self.src.len() && self.src[p] == b'\\' {
            if self.src[p + 1] == b'\n' {
                p += 2;
                continue;
            }
            if p + 2 < self.src.len() && self.src[p + 1] == b'\r' && self.src[p + 2] == b'\n' {
                p += 3;
                continue;
            }
            break;
        }
        if p < self.src.len() {
            Some(self.src[p])
        } else {
            None
        }
    }

    fn bump(&mut self) -> Option<u8> {
        while self.pos + 1 < self.src.len() && self.src[self.pos] == b'\\' {
            if self.src[self.pos + 1] == b'\n' {
                self.pos += 2;
                self.line += 1;
                continue;
            }
            if self.pos + 2 < self.src.len()
                && self.src[self.pos + 1] == b'\r'
                && self.src[self.pos + 2] == b'\n'
            {
                self.pos += 3;
                self.line += 1;
                continue;
            }
            break;
        }
        if self.pos < self.src.len() {
            let c = self.src[self.pos];
            self.pos += 1;
            if c == b'\n' {
                self.line += 1;
            }
            Some(c)
        } else {
            None
        }
    }

    pub fn next_token(&mut self, interner: &mut Interner) -> Token {
        let mut leading_space = false;

        // Skip whitespace and comments
        loop {
            match self.peek() {
                Some(b' ') | Some(b'\t') | Some(b'\r') | Some(0x0B) | Some(0x0C) => {
                    self.bump();
                    leading_space = true;
                }
                Some(b'\n') => {
                    self.bump();
                    self.at_bol = true;
                    leading_space = true;
                }
                Some(b'/') => {
                    let saved_pos = self.pos;
                    let saved_line = self.line;
                    self.bump();
                    match self.peek() {
                        Some(b'/') => {
                            self.bump();
                            leading_space = true;
                            while let Some(c) = self.peek() {
                                if c == b'\n' {
                                    break;
                                }
                                self.bump();
                            }
                        }
                        Some(b'*') => {
                            self.bump();
                            leading_space = true;
                            while let Some(c) = self.bump() {
                                if c == b'*' && self.peek() == Some(b'/') {
                                    self.bump();
                                    break;
                                }
                            }
                        }
                        _ => {
                            self.pos = saved_pos;
                            self.line = saved_line;
                            break;
                        }
                    }
                }
                _ => break,
            }
        }

        let mut flags = TokFlags::empty();
        if self.at_bol {
            flags |= TokFlags::BOL;
        }
        if leading_space {
            flags |= TokFlags::LEADING_SPACE;
        }
        self.at_bol = false;
        let tok_line = self.line;

        let c = match self.peek() {
            Some(ch) => ch,
            None => return Token::EOF,
        };

        // Identifier
        if is_ident_start(c) {
            let mut buf = [0u8; 128];
            let mut n = 0usize;
            while let Some(ch) = self.peek() {
                if is_ident_cont(ch) {
                    self.bump();
                    if n < buf.len() {
                        buf[n] = ch;
                        n += 1;
                    }
                } else {
                    break;
                }
            }
            let sym = interner.intern(&buf[..n]);
            return Token {
                kind: TokKind::Ident,
                flags,
                line: tok_line,
                sym,
                int_val: 0,
            };
        }

        // Numeric literal (pp-number)
        if c.is_ascii_digit() {
            let mut buf = [0u8; 64];
            let mut n = 0usize;
            let mut is_float = false;
            while let Some(ch) = self.peek() {
                if ch.is_ascii_alphanumeric() || ch == b'_' || ch == b'.' {
                    if ch == b'.' {
                        is_float = true;
                    }
                    self.bump();
                    if n < buf.len() {
                        buf[n] = ch;
                        n += 1;
                    }
                    if (ch == b'e' || ch == b'E' || ch == b'p' || ch == b'P')
                        && matches!(self.peek(), Some(b'+') | Some(b'-'))
                    {
                        is_float = true;
                        let sign = self.bump().unwrap();
                        if n < buf.len() {
                            buf[n] = sign;
                            n += 1;
                        }
                    }
                } else {
                    break;
                }
            }
            let slice = &buf[..n];
            let sym = interner.intern(slice);
            let (kind, int_val) = if is_float {
                (TokKind::FloatLit, 0)
            } else {
                (TokKind::IntLit, parse_c_int(slice))
            };
            return Token {
                kind,
                flags,
                line: tok_line,
                sym,
                int_val,
            };
        }

        // String literal
        if c == b'"' {
            self.bump();
            let mut buf = [0u8; 256];
            let mut n = 0usize;
            while let Some(ch) = self.bump() {
                if ch == b'"' {
                    break;
                }
                if ch == b'\\' {
                    if let Some(esc) = self.bump() {
                        let mapped = match esc {
                            b'n' => b'\n',
                            b't' => b'\t',
                            b'r' => b'\r',
                            b'0' => 0,
                            b'\\' => b'\\',
                            b'"' => b'"',
                            other => other,
                        };
                        if n < buf.len() {
                            buf[n] = mapped;
                            n += 1;
                        }
                    }
                } else if n < buf.len() {
                    buf[n] = ch;
                    n += 1;
                }
            }
            let sym = interner.intern(&buf[..n]);
            return Token {
                kind: TokKind::StrLit,
                flags,
                line: tok_line,
                sym,
                int_val: n as i64,
            };
        }

        // Character constant
        if c == b'\'' {
            self.bump();
            let mut val: i64 = 0;
            while let Some(ch) = self.bump() {
                if ch == b'\'' {
                    break;
                }
                let byte = if ch == b'\\' {
                    match self.bump().unwrap_or(0) {
                        b'n' => b'\n',
                        b't' => b'\t',
                        b'r' => b'\r',
                        b'0' => 0,
                        b'\\' => b'\\',
                        b'\'' => b'\'',
                        other => other,
                    }
                } else {
                    ch
                };
                val = (val << 8) | (byte as i64);
            }
            return Token {
                kind: TokKind::CharLit,
                flags,
                line: tok_line,
                sym: SYM_NONE,
                int_val: val,
            };
        }

        // Punctuators
        self.bump();
        let kind = match c {
            b'(' => TokKind::LParen,
            b')' => TokKind::RParen,
            b'[' => TokKind::LBracket,
            b']' => TokKind::RBracket,
            b'{' => TokKind::LBrace,
            b'}' => TokKind::RBrace,
            b'~' => TokKind::Tilde,
            b'?' => TokKind::Question,
            b':' => TokKind::Colon,
            b';' => TokKind::Semi,
            b',' => TokKind::Comma,
            b'.' => {
                if self.peek() == Some(b'.') {
                    self.bump();
                    if self.peek() == Some(b'.') {
                        self.bump();
                        TokKind::Ellipsis
                    } else {
                        TokKind::Dot
                    }
                } else {
                    TokKind::Dot
                }
            }
            b'#' => {
                if self.peek() == Some(b'#') {
                    self.bump();
                    TokKind::HashHash
                } else {
                    TokKind::Hash
                }
            }
            b'+' => match self.peek() {
                Some(b'+') => { self.bump(); TokKind::PlusPlus }
                Some(b'=') => { self.bump(); TokKind::PlusEq }
                _ => TokKind::Plus,
            },
            b'-' => match self.peek() {
                Some(b'-') => { self.bump(); TokKind::MinusMinus }
                Some(b'=') => { self.bump(); TokKind::MinusEq }
                Some(b'>') => { self.bump(); TokKind::Arrow }
                _ => TokKind::Minus,
            },
            b'*' => if self.peek() == Some(b'=') { self.bump(); TokKind::StarEq } else { TokKind::Star },
            b'/' => if self.peek() == Some(b'=') { self.bump(); TokKind::SlashEq } else { TokKind::Slash },
            b'%' => if self.peek() == Some(b'=') { self.bump(); TokKind::PercentEq } else { TokKind::Percent },
            b'^' => if self.peek() == Some(b'=') { self.bump(); TokKind::CaretEq } else { TokKind::Caret },
            b'!' => if self.peek() == Some(b'=') { self.bump(); TokKind::NotEq } else { TokKind::Bang },
            b'=' => if self.peek() == Some(b'=') { self.bump(); TokKind::EqEq } else { TokKind::Eq },
            b'&' => match self.peek() {
                Some(b'&') => { self.bump(); TokKind::AndAnd }
                Some(b'=') => { self.bump(); TokKind::AmpEq }
                _ => TokKind::Amp,
            },
            b'|' => match self.peek() {
                Some(b'|') => { self.bump(); TokKind::OrOr }
                Some(b'=') => { self.bump(); TokKind::PipeEq }
                _ => TokKind::Pipe,
            },
            b'<' => match self.peek() {
                Some(b'<') => {
                    self.bump();
                    if self.peek() == Some(b'=') { self.bump(); TokKind::ShlEq } else { TokKind::Shl }
                }
                Some(b'=') => { self.bump(); TokKind::Le }
                _ => TokKind::Lt,
            },
            b'>' => match self.peek() {
                Some(b'>') => {
                    self.bump();
                    if self.peek() == Some(b'=') { self.bump(); TokKind::ShrEq } else { TokKind::Shr }
                }
                Some(b'=') => { self.bump(); TokKind::Ge }
                _ => TokKind::Gt,
            },
            _ => TokKind::Semi,
        };

        Token {
            kind,
            flags,
            line: tok_line,
            sym: SYM_NONE,
            int_val: 0,
        }
    }
}
