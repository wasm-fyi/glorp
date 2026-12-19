use alloc::string::String;
use alloc::vec::Vec;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Delimiter {
    Parenthesis,
    Bracket,
    Brace,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Spacing {
    Alone,
    Joint,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum LitKind {
    Str,
    RawStr(u8),
    Byte,
    ByteStr,
    RawByteStr(u8),
    CStr,
    RawCStr(u8),
    Char,
    Int,
    Float,
}

#[derive(Clone, Debug)]
pub enum TokenTree {
    Group {
        delimiter: Delimiter,
        stream: Vec<TokenTree>,
        closed_cleanly: bool,
    },
    Ident {
        name: String,
        is_raw: bool,
    },
    Lifetime {
        name: String,
    },
    Punct {
        ch: char,
        spacing: Spacing,
    },
    Literal {
        kind: LitKind,
        text: String,
    },
}

pub struct LexResult {
    pub tree: Vec<TokenTree>,
    pub delim_errors: u32,
    pub lex_errors: u32,
    pub doc_comments: u32,
}
